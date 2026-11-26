// 调度有界消息查询与写入，复用内核边界并将 CAS、幂等和租约交给 v17 宿主原子提交。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../stories/domain/models/chat_session_failure.dart';
import '../../../stories/domain/services/message_api/message_api_failure.dart';
import '../../../stories/domain/services/message_api/message_api_host_port.dart';
import '../../../stories/domain/services/message_api/message_api_planner.dart';
import 'kernel_protocol.dart';
import 'message_api_mapper.dart';

/// Register [methods] in the owning RPC adapter after negotiating chat.write.v1.
/// This class never decodes authority from params and never implements storage.
/// Wrap an existing host lease with MessageApiLease(checkCurrent: lease.check).
final class MessageApiDispatcher {
  MessageApiDispatcher({required this.host, required this.projection,
    DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const methods = <String>{
    'chat.messages.get', 'chat.messages.last', 'chat.messages.set',
    'chat.messages.create', 'chat.messages.delete', 'chat.messages.rotate',
  };

  final MessageApiHostPort host;
  final MessageApiProjectionPort projection;
  final DateTime Function() _clock;
  final _tasks = <_MessageApiTask>{};
  bool _disposed = false;

  /// Throws only redacted KernelFailure. Indices refer to expectedRevision.
  Future<Map<String, Object?>> dispatch(String method, Object? rawParams, {
    required MessageApiContext context,
    required int expectedRevision,
    String? opId,
  }) {
    if (_disposed) {
      return Future.error(const KernelFailure(KernelError.unavailable));
    }
    if (_tasks.length >= KernelProtocol.maxPending) {
      return Future.error(const KernelFailure(KernelError.limit));
    }
    // A timed-out operation retains its slot until the underlying host settles.
    final lease = MessageApiLease(checkCurrent: context.lease.check);
    final trusted = MessageApiContext(sessionId: context.sessionId,
      epoch: context.epoch, frameId: context.frameId,
      capabilities: context.capabilities, lease: lease);
    final task = _MessageApiTask(lease);
    _tasks.add(task);
    task.timer = Timer(KernelProtocol.timeout, task.cancel);
    unawaited(_execute(task, method, rawParams, trusted, expectedRevision, opId));
    return task.response.future;
  }

  Future<void> _execute(_MessageApiTask task, String method, Object? rawParams,
      MessageApiContext context, int expectedRevision, String? opId) async {
    try {
      if (!methods.contains(method) || !KernelProtocol.revision(expectedRevision) ||
          !KernelProtocol.revision(context.epoch) ||
          !KernelProtocol.token.hasMatch(context.sessionId) ||
          !KernelProtocol.token.hasMatch(context.frameId)) {
        KernelProtocol.fail(KernelError.invalid);
      }
      final params = KernelProtocol.object(rawParams);
      final write = method != 'chat.messages.get' && method != 'chat.messages.last';
      context.require('chat.read.v1');
      if (write) {
        context.require('chat.write.v1');
      } else if (opId != null) {
        KernelProtocol.fail(KernelError.invalid);
      }
      _keys(method, params);
      final result = write
          ? await _write(method, params, context, expectedRevision, opId)
          : await _read(method, params, context, expectedRevision);
      context.lease.check();
      if (!task.response.isCompleted) {
        task.response.complete(result);
      }
    } catch (error) {
      if (!task.response.isCompleted) {
        task.response.completeError(_kernelError(error));
      }
    } finally {
      task.timer?.cancel();
      _tasks.remove(task);
    }
  }

  Future<Map<String, Object?>> _write(String method, Map<String, Object?> params,
      MessageApiContext context, int expectedRevision, String? opId) async {
    if (opId == null || !KernelProtocol.token.hasMatch(opId)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final digest = sha256.convert(utf8.encode(KernelProtocol.encode({
      'sessionId': context.sessionId, 'epoch': context.epoch,
      'frameId': context.frameId, 'method': method,
      'expectedRevision': expectedRevision, 'params': params,
    }))).toString();
    final operation = MessageApiOperation(context: context,
      expectedRevision: expectedRevision, opId: opId, digest: digest);
    final replay = await host.replay(operation);
    context.lease.check();
    if (replay != null) {
      return _receipt(replay, operation);
    }
    final snapshot = await host.snapshot(context);
    snapshot.check(context, expectedRevision);
    final viewSource = snapshot.requireViewSource();
    final planner = MessageApiPlanner(projection: projection);
    final options = params.containsKey('options') ? params['options'] : const <String, Object?>{};
    MessageApiMapper.refreshOptions(options, insertion: method == 'chat.messages.create');
    final optionMap = MessageApiMapper.object(options);
    final plan = switch (method) {
      'chat.messages.set' => planner.set(snapshot.stream,
        MessageApiMapper.patches(params['patches']), viewSource: viewSource),
      'chat.messages.create' => planner.create(snapshot.stream,
        MessageApiMapper.drafts(params['drafts']),
        viewSource: viewSource,
        insertBefore: MessageApiMapper.insertionIndex(optionMap, snapshot.stream.messages.length),
        newId: (index) => 'msg-api-${sha256.convert(utf8.encode(KernelProtocol.encode({
          'sessionId': context.sessionId, 'epoch': context.epoch,
          'frameId': context.frameId, 'opId': opId, 'digest': digest, 'index': index,
        })))}',
        createdAt: _clock().toUtc(), userName: snapshot.userName,
        assistantName: snapshot.assistantName),
      'chat.messages.delete' => planner.delete(snapshot.stream,
        MessageApiMapper.deletionIds(params['message_ids'], snapshot.stream.messages.length),
        viewSource: viewSource),
      'chat.messages.rotate' => planner.rotate(snapshot.stream,
        viewSource: viewSource,
        begin: MessageApiMapper.integer(params['begin']),
        middle: MessageApiMapper.integer(params['middle']),
        end: MessageApiMapper.integer(params['end'])),
      _ => throw const MessageApiFailure(MessageApiError.invalid),
    };
    if (plan.changed && expectedRevision == 9007199254740991) {
      KernelProtocol.fail(KernelError.limit);
    }
    final refresh = switch (optionMap['refresh']) {
      'none' => MessageApiRefresh.none,
      'all' => MessageApiRefresh.all,
      _ => MessageApiRefresh.affected,
    };
    context.require('chat.write.v1');
    final receipt = await host.commit(MessageApiCommit(operation: operation,
      before: plan.before, after: plan.after, changed: plan.changed,
      beforeViewSource: viewSource, afterViewSource: plan.afterViewSource,
      refresh: refresh));
    context.lease.check();
    return _receipt(receipt, operation, changed: plan.changed);
  }

  Future<Map<String, Object?>> _read(String method, Map<String, Object?> params,
      MessageApiContext context, int expectedRevision) async {
    final query = method == 'chat.messages.get' ? MessageApiMapper.query(params) : null;
    final snapshot = await host.snapshot(context);
    snapshot.check(context, expectedRevision, forWrite: false);
    if (query == null) {
      return KernelProtocol.object({'revision': snapshot.revision,
        'message_id': snapshot.stream.messages.length - 1});
    }
    final viewSource = snapshot.requireViewSource();
    return KernelProtocol.object({'revision': snapshot.revision, 'messages': [
      for (final item in query.select(snapshot.stream, viewSource))
        MessageApiMapper.view(item.messageId, item.record, item.metadata,
          includeSwipes: query.includeSwipes),
    ]});
  }

  static void _keys(String method, Map<String, Object?> params) {
    MessageApiMapper.allowed(params, switch (method) {
      'chat.messages.get' => const {'range', 'options'},
      'chat.messages.last' => const <String>{},
      'chat.messages.set' => const {'patches', 'options'},
      'chat.messages.create' => const {'drafts', 'options'},
      'chat.messages.delete' => const {'message_ids', 'options'},
      'chat.messages.rotate' => const {'begin', 'middle', 'end', 'options'},
      _ => const <String>{},
    });
  }

  static Map<String, Object?> _receipt(MessageApiReceipt receipt,
      MessageApiOperation operation, {bool? changed}) {
    if (receipt.sessionId != operation.context.sessionId ||
        receipt.epoch != operation.context.epoch || receipt.opId != operation.opId ||
        receipt.digest != operation.digest || !KernelProtocol.revision(receipt.revision) ||
        receipt.revision != operation.expectedRevision + (receipt.changed ? 1 : 0) ||
        (changed != null && receipt.changed != changed)) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    return KernelProtocol.object({
      'revision': receipt.revision, 'opId': receipt.opId, 'changed': receipt.changed,
    });
  }

  static KernelFailure _kernelError(Object error) {
    if (error is KernelFailure) {
      return error;
    }
    if (error is ChatSessionFailure) {
      return KernelFailure(error.kind == ChatSessionFailureKind.tooLarge
          ? KernelError.limit : KernelError.invalid);
    }
    if (error is MessageApiFailure) {
      return KernelFailure(switch (error.code) {
        MessageApiError.denied => KernelError.denied,
        MessageApiError.stale => KernelError.stale,
        MessageApiError.invalid => KernelError.invalid,
        MessageApiError.unavailable => KernelError.unavailable,
        MessageApiError.limit => KernelError.limit,
      });
    }
    return const KernelFailure(KernelError.unavailable);
  }

  void dispose() {
    _disposed = true;
    for (final task in _tasks) {
      task.cancel();
    }
  }
}

final class _MessageApiTask {
  _MessageApiTask(this.lease);
  final MessageApiLease lease;
  final response = Completer<Map<String, Object?>>();
  Timer? timer;

  void cancel() {
    lease.cancel();
    if (!response.isCompleted) {
      response.completeError(const KernelFailure(KernelError.unavailable));
    }
  }
}
