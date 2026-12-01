// 串行协调会话变量的读取、同步变换和持久提交，并以修订与稳定候选身份约束发布。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_session.dart';
import '../models/variable_values.dart';

typedef SessionVariableCurrent = bool Function();
typedef SessionVariableTransform = Map<String, Object?> Function(
  Map<String, Object?> current,
);

/// 不提前修改 live session，持久化与发布由会话 owner 执行。
final class SessionVariableWriteResult {
  const SessionVariableWriteResult({
    required this.session,
    required this.stream,
    required this.expectedRevision,
  });

  final ChatSession session;
  final ChatMessageStream stream;
  final int expectedRevision;
}

/// 同一会话共享串行队列，读取、同步变换和保存发布作为一个完整任务执行。
/// 同步变换期间重入立即拒绝；调用方将原会话、stream、revision 与租约交给保存 owner。
final class SessionVariableWriter {
  const SessionVariableWriter();

  static const maxQueuedWrites = 16;
  static final _turns = Expando<_SessionVariableTurn>();
  static final _queues = Expando<_SessionVariableQueue>();
  static final _scopeQueues = <String, _SessionVariableQueue>{};
  static final Object _queueZoneKey = Object();
  static final Object _scopeQueueZoneKey = Object();

  Future<T> serializeScope<T>(
    String scopeKey,
    Future<T> Function() operation, {
    required SessionVariableCurrent isCurrent,
    required Future<void> revoked,
  }) {
    if (scopeKey.isEmpty || scopeKey.length > 512) {
      throw ArgumentError.value(scopeKey, 'scopeKey');
    }
    if (identical(Zone.current[_scopeQueueZoneKey], scopeKey)) {
      throw StateError('变量操作不可重入同一作用域');
    }
    if (!isCurrent()) throw StateError('当前变量租约已失效');
    late final _SessionVariableQueue queue;
    queue = _scopeQueues[scopeKey] ??= _SessionVariableQueue(
      onIdle: () {
        if (identical(_scopeQueues[scopeKey], queue)) {
          _scopeQueues.remove(scopeKey);
        }
      },
    );
    return queue.enqueue(
      () => runZoned<Future<T>>(
        () async {
          if (!isCurrent()) throw StateError('当前变量租约已失效');
          final result = await operation();
          if (!isCurrent()) throw StateError('当前变量租约已失效');
          return result;
        },
        zoneValues: {_scopeQueueZoneKey: scopeKey},
      ),
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  Future<T> serialize<T>(
    ChatSession session,
    Future<T> Function() operation, {
    required SessionVariableCurrent isCurrent,
    required Future<void> revoked,
  }) {
    if (_turns[session] != null ||
        identical(Zone.current[_queueZoneKey], session) ||
        identical(Zone.current[_scopeQueueZoneKey], session.id)) {
      throw StateError('变量变换回调不可重入同一会话');
    }
    if (!isCurrent()) {
      throw StateError('当前会话变量租约已失效');
    }
    late final _SessionVariableQueue queue;
    queue = _queues[session] ??= _SessionVariableQueue(
      onIdle: () {
        if (identical(_queues[session], queue)) _queues[session] = null;
      },
    );
    return queue.enqueue<T>(
      () => runZoned<Future<T>>(
        () async {
          if (!isCurrent()) {
            throw StateError('当前会话变量租约已失效');
          }
          final result = await operation();
          if (!isCurrent()) {
            throw StateError('当前会话变量租约已失效');
          }
          return result;
        },
        zoneValues: {_queueZoneKey: session},
      ),
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  SessionVariableWriteResult prepareChat(
    ChatSession session,
    SessionVariableTransform update, {
    SessionVariableCurrent? isCurrent,
  }) => _prepare(
    session,
    read: (stream) => stream.chatVariables,
    replace: (stream, values) => stream.copyWith(
      chatMetadata: {...stream.chatMetadata, 'variables': values},
    ),
    update: update,
    isCurrent: isCurrent,
  );

  /// 角色库托管数据仍由角色仓库的 CAS 入口写入。
  SessionVariableWriteResult prepareCharacter(
    ChatSession session,
    SessionVariableTransform update, {
    SessionVariableCurrent? isCurrent,
  }) {
    if (session.character.isLibraryManaged) {
      throw StateError('角色库变量必须经共享变量仓库修改');
    }
    return _prepare(
      session,
      read: (stream) => stream.characterVariables,
      replace: (stream, values) => stream.copyWith(characterVariables: values),
      update: update,
      isCurrent: isCurrent,
    );
  }

  SessionVariableWriteResult prepareMessage(
    ChatSession session,
    String messageId,
    String candidateId,
    SessionVariableTransform update, {
    SessionVariableCurrent? isCurrent,
  }) {
    ChatMessageRecord message(ChatMessageStream stream) {
      final index = stream.indexOfId(messageId);
      final record = index < 0 ? null : stream.messageAt(index);
      if (record == null || !record.candidateIds.contains(candidateId)) {
        throw StateError('变量目标消息或候选已失效');
      }
      return record;
    }

    return _prepare(
      session,
      read: (stream) {
        final record = message(stream);
        return record.variables[record.candidateIds.indexOf(candidateId)];
      },
      replace: (stream, values) {
        final record = message(stream);
        final variables = [...record.variables];
        variables[record.candidateIds.indexOf(candidateId)] = values;
        final updated = ChatMessageRecord(
          id: record.id,
          role: record.role,
          name: record.name,
          hidden: record.hidden,
          mes: record.mes,
          createdAt: record.createdAt,
          swipes: record.swipes,
          candidateIds: record.candidateIds,
          swipeId: record.swipeId,
          variables: variables,
          swipeInfo: record.swipeInfo,
          extra: record.extra,
        );
        return stream.copyWith(
          messages: [
            for (final item in stream.messages)
              item.id == messageId ? updated : item,
          ],
        );
      },
      update: update,
      isCurrent: isCurrent,
    );
  }

  /// 共享文档由原 owner 负责快照和 CAS；这里只运行受守卫的同步变换。
  Map<String, Object?> transformShared(
    ChatSession session,
    Map<String, Object?> current,
    SessionVariableTransform update, {
    SessionVariableCurrent? isCurrent,
  }) => _withTurn(session, isCurrent: isCurrent, operation: () {
    final expectedRevision = session.revision;
    final before = session.messageStream;
    final values = _transform(current, update);
    if (session.revision != expectedRevision ||
        !identical(session.messageStream, before)) {
      throw StateError('变量变换期间会话已变化');
    }
    return values;
  });

  SessionVariableWriteResult _prepare(
    ChatSession session, {
    required Map<String, Object?> Function(ChatMessageStream stream) read,
    required ChatMessageStream Function(
      ChatMessageStream stream,
      Map<String, Object?> values,
    ) replace,
    required SessionVariableTransform update,
    required SessionVariableCurrent? isCurrent,
  }) => _withTurn(session, isCurrent: isCurrent, operation: () {
    final before = session.messageStream;
    final expectedRevision = session.revision;
    final values = _transform(read(before), update);
    final stream = replace(before, values);
    if (session.revision != expectedRevision ||
        !identical(session.messageStream, before)) {
      throw StateError('变量变换期间会话已变化');
    }
    return SessionVariableWriteResult(
      session: session,
      stream: stream,
      expectedRevision: expectedRevision,
    );
  });

  Map<String, Object?> _transform(
    Map<String, Object?> values,
    SessionVariableTransform update,
  ) {
    final frozen = VariableValues(values).entries;
    final current = (jsonDecode(jsonEncode(frozen)) as Map)
        .cast<String, Object?>();
    return VariableValues(update(current)).entries;
  }

  T _withTurn<T>(
    ChatSession session, {
    required SessionVariableCurrent? isCurrent,
    required T Function() operation,
  }) {
    if (_turns[session] != null) {
      throw StateError('变量变换回调不可重入同一会话');
    }
    _turns[session] = _SessionVariableTurn();
    try {
      if (isCurrent?.call() == false) {
        throw StateError('当前会话变量租约已失效');
      }
      final result = operation();
      if (isCurrent?.call() == false) {
        throw StateError('当前会话变量租约已失效');
      }
      return result;
    } finally {
      _turns[session] = null;
    }
  }
}

final class _SessionVariableTurn {}

final class _SessionVariableQueue {
  _SessionVariableQueue({required this.onIdle});

  final void Function() onIdle;
  final _pending = Queue<_SessionVariableJob>();
  _SessionVariableJob? _running;
  bool _draining = false;
  bool _disposed = false;

  void _releaseIfIdle() {
    if (!_draining && _pending.isEmpty && _running == null && !_disposed) {
      _disposed = true;
      onIdle();
    }
  }

  Future<T> enqueue<T>(
    Future<T> Function() operation, {
    SessionVariableCurrent? isCurrent,
    required Future<void> revoked,
  }) {
    if (_disposed) throw StateError('会话变量写入队列已释放');
    if (_pending.length >= SessionVariableWriter.maxQueuedWrites) {
      throw StateError('会话变量写入队列已满');
    }
    if (isCurrent?.call() == false) {
      throw StateError('当前会话变量租约已失效');
    }
    final job = _SessionVariableJob(operation, isCurrent);
    _pending.addLast(job);
    job.revocation = revoked.asStream().listen((_) => _cancel(job));
    if (!_draining) {
      _draining = true;
      scheduleMicrotask(_drain);
    }
    return job.result.future;
  }

  void _cancel(_SessionVariableJob job) {
    if (job.result.isCompleted) return;
    if (identical(_running, job)) return;
    if (_pending.remove(job)) {
      unawaited(job.revocation?.cancel());
      job.result.completeError(StateError('当前会话变量租约已失效'));
      _releaseIfIdle();
    }
  }

  Future<void> _drain() async {
    try {
      while (_pending.isNotEmpty) {
        final job = _running = _pending.removeFirst();
        try {
          if (job.isCurrent?.call() == false) {
            throw StateError('当前会话变量租约已失效');
          }
          final value = await job.operation();
          if (!job.result.isCompleted) job.result.complete(value);
        } catch (error, stack) {
          if (!job.result.isCompleted) job.result.completeError(error, stack);
        } finally {
          // 订阅取消只是清理监听；等待其返回会把后续任务带到订阅所在的
          // 根 zone，跳过 fake async 的微任务队列。取消本身是同步生效的。
          unawaited(job.revocation?.cancel());
          _running = null;
        }
      }
    } finally {
      _draining = false;
      if (_pending.isNotEmpty) {
        _draining = true;
        scheduleMicrotask(_drain);
      } else {
        _releaseIfIdle();
      }
    }
  }
}

final class _SessionVariableJob<T> {
  _SessionVariableJob(this.operation, this.isCurrent);

  final Future<T> Function() operation;
  final SessionVariableCurrent? isCurrent;
  StreamSubscription<void>? revocation;
  final result = Completer<T>();
}
