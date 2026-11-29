// 处理内部 RPC 协商、变量写穿确认、事件订阅与 renderer 生命周期。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'kernel_host_bridge.dart';
import 'kernel_protocol.dart';
import 'kernel_snapshot.dart';

/// Local application entry for already-authorized native calls. This is not a
/// renderer wire protocol and does not manufacture/upgrade wire feature grants.
/// Business owners still enforce authorization, resource limits and session CAS.
final class KernelNativeRpcAdapter {
  KernelNativeRpcAdapter({required this.host});

  static const _cancelMethod = 'generation.cancel';
  static const _generationMethods = {'generation.start', 'generation.raw'};
  static const _hostErrorCodes = {
    'busy', 'conflict', 'denied', 'invalid', 'limit', 'revoked', 'save_failed',
    'stale', 'storage_needs_reset', 'unavailable',
  };

  final KernelNativeHostBridge host;
  Future<void> _tail = Future<void>.value();
  int _pending = 0;
  bool _cancelPending = false;
  bool _closed = false;

  Set<String> get supportedMethods =>
      Set<String>.unmodifiable(host.supportedNativeMethods);

  bool _isCurrent(KernelNativeRequestContext request, DateTime deadline) {
    try {
      return !_closed && DateTime.now().isBefore(deadline) &&
          request.isCurrent() && (request.nativeLease?.isCurrent() ?? true);
    } catch (_) {
      return false;
    }
  }

  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required KernelNativeRequestContext request,
  }) async {
    if (_closed) KernelProtocol.fail(KernelError.unavailable);
    final cancel = method == _cancelMethod;
    late final DateTime deadline;
    late final Map<String, Object?> safe;
    late final Future<void> revoked;
    try {
      deadline = request.deadline;
      if (!_isCurrent(request, deadline)) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      // Keep one slot for cancellation even when ordinary work is saturated.
      if (cancel ? _cancelPending : _pending >= KernelProtocol.maxPending - 1) {
        KernelProtocol.fail(KernelError.limit);
      }
      if (!host.supportedNativeMethods.contains(method)) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      safe = KernelProtocol.object(params);
      revoked = request.revoked;
    } on KernelFailure {
      rethrow;
    } catch (_) {
      KernelProtocol.fail(KernelError.unavailable);
    }

    final lease = KernelWriteLease(isCurrent: () => _isCurrent(request, deadline));
    void Function()? revoke = lease.cancel;
    unawaited(revoked.then<void>(
      (_) => revoke?.call(),
      onError: (Object _) => revoke?.call(),
    ));
    if (cancel) {
      _cancelPending = true;
    } else {
      _pending++;
    }

    Future<Object?> run() async {
      var inHost = false;
      try {
        lease.check();
        inHost = true;
        final result = await host.dispatchNative(
          method, safe, request: request, lease: lease,
        );
        inHost = false;
        lease.check();
        final copied = KernelProtocol.copyJson(result);
        lease.check();
        return copied;
      } catch (error) {
        lease.check();
        if (error is KernelFailure) rethrow;
        if (inHost && error is StateError) {
          final code = error.message;
          if (_hostErrorCodes.contains(code)) throw StateError(code);
        }
        KernelProtocol.fail(KernelError.unavailable);
      } finally {
        // The native caller may settle its RPC on revocation, but this Future
        // and the gate must track the real host work until it exits.
        revoke = null;
        lease.cancel();
        if (cancel) {
          _cancelPending = false;
        } else {
          _pending--;
        }
      }
    }

    // Generation owners control admission to their potentially long jobs.
    // Cancellation must reach them without waiting for generation or writes.
    if (cancel || _generationMethods.contains(method)) {
      return Future<Object?>.microtask(run);
    }
    final response = _tail.then((_) => run());
    _tail = response.then<void>((_) {}, onError: (Object _) {});
    return response;
  }

  void dispose() => _closed = true;
}

final class KernelRpcAdapter {
  KernelRpcAdapter({
    required this.host,
    required this.frameId,
    Set<String> features = const {'state.v1'},
  }) {
    if (!KernelProtocol.token.hasMatch(frameId) || frameId.length > 96 ||
        !KernelProtocol.validFeatures(features)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    _available = Set.unmodifiable(_implementedFeatures(host));
    _methods = Set.unmodifiable(host.supportedMethods);
    _offered = Set.unmodifiable(KernelProtocol.supportedSubset(
      features.intersection(_available),
    ));
  }

  static Set<String> _implementedFeatures(KernelHostBridge host) {
    final supported = host.supportedFeatures.intersection(KernelProtocol.features);
    supported.removeWhere((feature) => KernelProtocol.methodFeatures.entries
        .where((entry) => entry.value == feature)
        .any((entry) => !host.supportedMethods.contains(entry.key) ||
            (KernelProtocol.readMethods.contains(entry.key) &&
                host is! KernelReadonlyHostBridge) ||
            (KernelProtocol.messageMethods.contains(entry.key) &&
                host is! KernelMessageHostBridge)));
    return KernelProtocol.supportedSubset(supported);
  }

  final KernelHostBridge host;
  /// 每个 renderer 独占的标识；宿主须绑定到独立 WebView，不能复用。
  final String frameId;
  late final Set<String> _available;
  late final Set<String> _methods;
  late final Set<String> _offered;
  final _pending = <String, _Task>{};
  final _operations = <String, ({String digest, int revision, String checksum})>{};
  final _subscriptions = <String, String>{};
  Set<String>? _features;
  Future<void> _tail = Future.value();
  bool _closed = false;
  bool _emitWaiting = false;
  int _workCount = 0;
  int _revision = 0;
  int _eventSequence = 0;
  bool get isClosed => _closed;
  int get revision => _revision;
  Set<String> get features => Set.unmodifiable(_features ?? const <String>{});
  Set<String> get offeredFeatures => _offered;

  /// 错误仅返回固定分类，不反射正文、异常、URL 或凭据。
  Future<String> receive(String raw) {
    KernelRequest request;
    try {
      request = KernelRequest.decode(raw);
    } on KernelFailure catch (failure) {
      return Future.value(_response(null, error: failure.code));
    }
    final id = request.id as String;
    if (request.frameId != frameId) {
      return Future.value(_response(id, error: KernelError.denied));
    }
    if (_closed) {
      return Future.value(_response(id, error: KernelError.unavailable));
    }
    if (_pending.containsKey(id)) {
      return Future.value(_response(id, error: KernelError.invalid));
    }
    if (request.method == 'kernel.cancel') {
      return Future.value(_cancel(id, request));
    }
    if (_workCount >= KernelProtocol.maxPending ||
        (_emitWaiting && request.method == 'events.emitAndWait')) {
      return Future.value(_response(id, error: KernelError.limit));
    }
    if (request.method == 'kernel.negotiate' && _workCount != 0) {
      return Future.value(_response(id, error: KernelError.stale));
    }
    final task = _Task();
    _pending[id] = task;
    _workCount++;
    if (request.method == 'events.emitAndWait') {
      _emitWaiting = true;
    }
    task.timer = Timer(KernelProtocol.timeout,
      () => _finish(id, task, error: KernelError.unavailable));
    // 回包超时不释放宿主执行槽；后继写须等前序调用实际退出。
    _tail = _tail.then((_) async {
      try {
        task.lease.check();
        final result = await _handle(request, task.lease);
        task.lease.check();
        _finish(id, task, result: result);
      } on KernelFailure catch (failure) {
        _finish(id, task, error: failure.code);
      } catch (_) {
        _finish(id, task, error: KernelError.unavailable);
      } finally {
        _workCount--;
        if (request.method == 'events.emitAndWait') {
          _emitWaiting = false;
        }
      }
    });
    return task.response.future;
  }

  String _cancel(String id, KernelRequest request) {
    try {
      KernelProtocol.keys(request.params, {'id'});
      final target = request.params['id'];
      if (target is! String || !KernelProtocol.token.hasMatch(target) || request.opId != null) {
        KernelProtocol.fail(KernelError.invalid);
      }
      final task = _pending[target];
      if (task != null) {
        _finish(target, task, error: KernelError.unavailable);
      }
      return _response(id, result: {'cancelled': task != null});
    } on KernelFailure catch (failure) {
      return _response(id, error: failure.code);
    }
  }

  Future<Map<String, Object?>> _handle(KernelRequest request, KernelWriteLease lease) async {
    final method = request.method as String;
    if (method == 'kernel.negotiate') {
      if (request.opId != null) {
        KernelProtocol.fail(KernelError.invalid);
      }
      return _negotiate(request.params);
    }
    final agreed = _features;
    if (agreed == null) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    final feature = KernelProtocol.methodFeatures[method];
    if (feature == null || !_methods.contains(method) || !_available.contains(feature)) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    if (!agreed.contains(feature)) {
      KernelProtocol.fail(KernelError.denied);
    }
    if (method == 'vars.set') {
      return _write(request, lease);
    }
    if (KernelProtocol.messageMethods.contains(method)) {
      final messenger = host;
      if (messenger is! KernelMessageHostBridge) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      final rev = request.revision;
      final opId = request.opId;
      if (rev is! int || (opId != null && opId is! String)) {
        KernelProtocol.fail(KernelError.invalid);
      }
      final result = await (messenger as KernelMessageHostBridge).dispatchMessage(
        method,
        request.params,
        frameId: frameId,
        capabilities: agreed,
        expectedRevision: rev,
        opId: opId as String?,
        lease: lease,
      );
      lease.check();
      final safe = KernelProtocol.object(result);
      final nextRev = safe['revision'];
      if (nextRev is int && nextRev > _revision) {
        _revision = nextRev;
      }
      return safe;
    }
    if (request.opId != null) {
      KernelProtocol.fail(KernelError.invalid);
    }
    if (KernelProtocol.readMethods.contains(method)) {
      if (method == 'session.state') {
        KernelProtocol.keys(request.params, const {});
      }
      // 保留全部入参交给服务校验，不能丢弃多余字段而把非法请求洗成合法请求。
      final reader = host;
      if (reader is! KernelReadonlyHostBridge) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      final result = await (reader as KernelReadonlyHostBridge).dispatchRead(
        method,
        request.params,
        lease: lease,
      );
      lease.check();
      final safe = KernelProtocol.object(result);
      if (method == 'session.state') {
        KernelProtocol.keys(safe, {'sessionId', 'revision', 'updatedAt'});
        if (safe['sessionId'] is! String || safe['updatedAt'] is! String ||
            !KernelProtocol.revision(safe['revision'])) {
          KernelProtocol.fail(KernelError.invalid);
        }
        final nextRevision = safe['revision'] as int;
        if (nextRevision < _revision) KernelProtocol.fail(KernelError.stale);
        _revision = nextRevision;
      }
      return safe;
    }
    if (method == 'state.snapshot' || method == 'state.reset' || method == 'state.flush') {
      KernelProtocol.keys(request.params, const {});
      if (method == 'state.flush') {
        await host.flush(lease);
        lease.check();
      }
      return (await _snapshot(lease)).toWire();
    }
    if (method == 'chat.get') {
      KernelProtocol.keys(request.params, const {});
      return {'messages': (await _snapshot(lease)).messages};
    }
    if (method == 'vars.get') {
      KernelProtocol.keys(request.params, {'target'});
      final target = KernelVariableTarget.fromJson(KernelProtocol.object(request.params['target']));
      final snapshot = await _snapshot(lease);
      _checkTarget(target, snapshot);
      return {'variables': snapshot.variables[target.key] ?? const <String, Object?>{}};
    }
    if (method == 'events.subscribe' || method == 'events.unsubscribe') {
      KernelProtocol.keys(request.params, {'event', 'subscriptionId'});
      final event = request.params['event'];
      final sub = request.params['subscriptionId'];
      if (!KernelProtocol.eventName(event) || sub is! String || !KernelProtocol.token.hasMatch(sub)) {
        KernelProtocol.fail(KernelError.invalid);
      }
      if (method == 'events.unsubscribe') {
        final removed = _subscriptions[event] == sub;
        if (removed) {
          _subscriptions.remove(event);
        }
        return {'removed': removed};
      }
      if (!_subscriptions.containsKey(event) && _subscriptions.length >= 128) {
        KernelProtocol.fail(KernelError.limit);
      }
      _subscriptions[event as String] = sub;
      return {'subscribed': true};
    }
    if (method == 'events.emit' || method == 'events.emitAndWait') {
      KernelProtocol.keys(request.params, {'event', 'args'});
      final event = request.params['event'];
      final args = request.params['args'];
      if (!KernelProtocol.eventName(event) || args is! List<Object?>) {
        KernelProtocol.fail(KernelError.invalid);
      }
      final name = event as String;
      if (!name.startsWith('th:')) {
        KernelProtocol.fail(KernelError.denied);
      }
      await host.emit(name, args, awaitListeners: method == 'events.emit', lease: lease);
      lease.check();
      return {'emitted': true};
    }
    KernelProtocol.fail(KernelError.unavailable);
  }

  Map<String, Object?> _negotiate(Map<String, Object?> params) {
    KernelProtocol.keys(params, {'abi', 'features'});
    if (_features != null) {
      KernelProtocol.fail(KernelError.stale);
    }
    final requested = params['features'];
    if (params['abi'] != KernelProtocol.abi) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    if (requested is! List || requested.length > 32 ||
        requested.any((item) => item is! String || !KernelProtocol.token.hasMatch(item)) ||
        requested.toSet().length != requested.length) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final agreed = KernelProtocol.supportedSubset(
      requested.cast<String>().toSet().intersection(_offered),
    );
    if (!agreed.contains('state.v1')) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    // 协商不读取资源或伪造 state；资源镜像通过 resource.snapshot 单独获取。
    _features = Set.unmodifiable(agreed);
    return {'abi': KernelProtocol.abi, 'frameId': frameId, 'features': agreed.toList()..sort()};
  }

  KernelSnapshot _visible(KernelSnapshot snapshot) => KernelSnapshot(
    revision: snapshot.revision,
    messages: features.contains('chat.read.v1') ? snapshot.messages : const [],
    variables: features.contains('vars.v1') ? snapshot.variables : const {},
  );

  Future<KernelSnapshot> _snapshot(KernelWriteLease lease) async {
    final snapshot = await host.snapshot(lease: lease);
    lease.check();
    if (snapshot.revision < _revision) {
      KernelProtocol.fail(KernelError.stale);
    }
    final visible = _visible(snapshot);
    _revision = snapshot.revision;
    return visible;
  }

  Future<Map<String, Object?>> _write(KernelRequest request, KernelWriteLease lease) async {
    KernelProtocol.keys(request.params, {'target', 'variables'});
    final opId = request.opId;
    if (opId is! String || !RegExp('^${RegExp.escape(frameId)}:op:[1-9][0-9]{0,9}\$').hasMatch(opId)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final digest = sha256.convert(utf8.encode(KernelProtocol.encode({
      'revision': request.revision, 'params': request.params,
    }))).toString();
    final previous = _operations[opId];
    if (previous != null) {
      if (previous.digest != digest) {
        KernelProtocol.fail(KernelError.invalid);
      }
      return {'opId': opId, 'revision': previous.revision, 'checksum': previous.checksum};
    }
    if (_operations.length >= KernelProtocol.maxOperations) {
      KernelProtocol.fail(KernelError.limit);
    }
    final target = KernelVariableTarget.fromJson(KernelProtocol.object(request.params['target']));
    final values = KernelProtocol.object(request.params['variables']);
    final before = await _snapshot(lease);
    if (request.revision != before.revision) {
      KernelProtocol.fail(KernelError.stale);
    }
    _checkTarget(target, before);
    final next = await host.replaceVariables(expectedRevision: before.revision, opId: opId,
      target: target, variables: values, lease: lease);
    lease.check();
    if (next.revision != before.revision + 1 || next.revision < _revision) {
      KernelProtocol.fail(KernelError.stale);
    }
    final visible = _visible(next);
    _revision = next.revision;
    _operations[opId] = (digest: digest, revision: next.revision, checksum: visible.checksum);
    return {'opId': opId, 'revision': next.revision, 'checksum': visible.checksum};
  }

  void _checkTarget(KernelVariableTarget target, KernelSnapshot snapshot) {
    if (target.type != 'message') {
      return;
    }
    final matches = snapshot.messages.where((message) => message['id'] == target.messageId);
    if (matches.isEmpty || (target.swipeId as int) >= (matches.single['swipes'] as List).length) {
      KernelProtocol.fail(KernelError.stale);
    }
  }

  /// 无订阅、未协商或已销毁时返回 null；调用方按序发给同一帧。
  String? event(String name, List<Object?> args) {
    if (_closed || !features.contains('events.v1') || !_subscriptions.containsKey(name)) {
      return null;
    }
    if (!KernelProtocol.eventName(name)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final result = KernelProtocol.encode({'abi': KernelProtocol.abi, 'kind': 'event',
      'frameId': frameId, 'sequence': _eventSequence, 'event': name, 'args': args});
    _eventSequence++;
    return result;
  }

  /// 完整权威快照；同一 renderer 的所有推送和响应必须经同一有序通道发送。
  String? snapshotMessage(KernelSnapshot snapshot) {
    if (_closed || !features.contains('chat.read.v1')) {
      return null;
    }
    if (snapshot.revision < _revision) {
      KernelProtocol.fail(KernelError.stale);
    }
    final result = KernelProtocol.encode({'abi': KernelProtocol.abi, 'kind': 'state.snapshot',
      'frameId': frameId, ..._visible(snapshot).toWire()});
    _revision = snapshot.revision;
    return result;
  }

  /// v1 patch 是 messages/variables 的有界整列替换；baseRevision 不匹配须 reset。
  String? patchMessage({required int baseRevision, required KernelSnapshot snapshot, String? opId}) {
    if (_closed || !features.contains('chat.read.v1')) {
      return null;
    }
    if (baseRevision != _revision || snapshot.revision <= baseRevision ||
        (opId != null && !KernelProtocol.token.hasMatch(opId))) {
      KernelProtocol.fail(KernelError.stale);
    }
    final result = KernelProtocol.encode({'abi': KernelProtocol.abi, 'kind': 'state.patch',
      'frameId': frameId, 'baseRevision': baseRevision, 'opId': opId,
      ..._visible(snapshot).toWire()});
    _revision = snapshot.revision;
    return result;
  }

  String? resetMessage() {
    if (_closed || !features.contains('chat.read.v1')) {
      return null;
    }
    return KernelProtocol.encode({'abi': KernelProtocol.abi, 'kind': 'state.reset', 'frameId': frameId});
  }

  String _response(String? id, {Map<String, Object?>? result, KernelError? error}) {
    Map<String, Object?> envelope(Map<String, Object?> value, KernelError? failure) => {
      'abi': KernelProtocol.abi, 'kind': 'response', 'frameId': frameId,
      'id': id, 'ok': failure == null, 'revision': _revision,
      'result': value, 'error': failure?.name,
    };
    try {
      return KernelProtocol.encode(envelope(result ?? const {}, error));
    } on KernelFailure catch (failure) {
      return jsonEncode(envelope(const {}, failure.code));
    }
  }

  void _finish(String id, _Task task, {Map<String, Object?>? result, KernelError? error}) {
    task.timer?.cancel();
    task.lease.cancel();
    if (identical(_pending[id], task)) {
      _pending.remove(id);
    }
    if (task.response.isCompleted) {
      return;
    }
    task.response.complete(_response(id, result: result, error: error));
  }

  /// renderer gone / 导航 / stop 时须调用，所有未完成响应立即 unavailable。
  void dispose() {
    if (_closed) {
      return;
    }
    _closed = true;
    _features = null;
    _subscriptions.clear();
    _operations.clear();
    for (final entry in _pending.entries.toList()) {
      _finish(entry.key, entry.value, error: KernelError.unavailable);
    }
  }
}

final class _Task {
  _Task() : lease = KernelWriteLease();
  final KernelWriteLease lease;
  final response = Completer<String>();
  Timer? timer;
}
