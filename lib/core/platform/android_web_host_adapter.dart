// 将 Android 现有通道接入实例级生命周期、定向消息和可撤销请求租约。
import 'dart:async';

import 'package:flutter/services.dart';

import 'web_host_port.dart';

typedef AndroidWebHostInvoker = Future<Object?> Function(
  String method,
  Map<String, Object?> arguments,
);

final class AndroidWebHostWorkBudget {
  int _working = 0;
}

/// 通道命令与可信文档解码由各宿主提供；没有原生命令的能力明确返回 false。
final class AndroidWebHostAdapter
    implements WebHostLifecyclePort, WebHostViewportPort, WebHostMessagePort {
  AndroidWebHostAdapter({
    required this.instance,
    required this.invoke,
    required this.isCurrent,
    required this.stop,
    this.suspendMethod,
    this.resumeMethod,
    this.viewportMethod,
    this.viewportArguments,
    this.messageMethod,
    this.messageArguments,
    this.messageResultAccepted,
    this.decodeMessage,
    AndroidWebHostWorkBudget? workBudget,
  }) : _workBudget = workBudget ?? AndroidWebHostWorkBudget();

  final WebHostInstance instance;
  final AndroidWebHostInvoker invoke;
  final bool Function() isCurrent;
  final Future<void> Function() stop;
  final String? suspendMethod, resumeMethod, viewportMethod, messageMethod;
  final Map<String, Object?> Function(WebHostViewport)? viewportArguments;
  final Map<String, Object?> Function(WebHostMessage)? messageArguments;
  final bool Function(Object?)? messageResultAccepted;
  final WebHostMessage Function(Map<Object?, Object?>)? decodeMessage;

  WebHostLifecycleHandler? _lifecycleHandler;
  WebHostMessageHandler? _messageHandler;
  WebHostLifecycleState _state = WebHostLifecycleState.detached;
  WebHostFailure? _failure;
  final _documents = <String, WebHostDocumentIdentity>{};
  final _requests = <String, AndroidWebHostMessageLease>{};
  final _seenRequests = <String>{};
  int _requestIdHighWater = 0;
  final AndroidWebHostWorkBudget _workBudget;
  bool _disposed = false;
  bool _suspending = false;
  bool get _terminal =>
      _state == WebHostLifecycleState.stopped ||
      _state == WebHostLifecycleState.failed ||
      _state == WebHostLifecycleState.disposed;

  bool owns(WebHostInstance candidate) =>
      !_disposed && candidate == instance && isCurrent();
  bool get hasMessageHandler => !_disposed && _messageHandler != null;
  bool get _accepting =>
      owns(instance) &&
      !_suspending &&
      (_state == WebHostLifecycleState.loading ||
          _state == WebHostLifecycleState.ready);

  @override
  void setLifecycleHandler(
    WebHostInstance candidate,
    WebHostLifecycleHandler? handler,
  ) {
    if (!owns(candidate)) return;
    _lifecycleHandler = handler;
    handler?.call(
      WebHostLifecycleEvent(
        instance: instance,
        state: _state,
        failure: _failure,
      ),
    );
  }

  @override
  Future<bool> suspend(WebHostInstance candidate) async {
    if (!owns(candidate) || suspendMethod == null || !_accepting) return false;
    _suspending = true;
    revokeRequests(const WebHostFailure('cancelled'));
    try {
      final accepted = await _command(suspendMethod!, const {});
      if (!owns(candidate)) return false;
      if (accepted) publishLifecycle(WebHostLifecycleState.suspended);
      return accepted;
    } finally {
      _suspending = false;
    }
  }

  @override
  Future<bool> resume(WebHostInstance candidate) async {
    if (!owns(candidate) ||
        resumeMethod == null ||
        _state != WebHostLifecycleState.suspended) {
      return false;
    }
    final accepted = await _command(resumeMethod!, const {});
    if (!owns(candidate)) return false;
    if (accepted) publishLifecycle(WebHostLifecycleState.ready);
    return accepted;
  }

  @override
  Future<void> disposeInstance(WebHostInstance candidate) async {
    if (candidate != instance || _disposed) return;
    final shouldStop = isCurrent();
    close();
    if (shouldStop) await stop();
  }

  /// 外层原通道已经停用时只释放本地状态，不向可能已换代的通道发送 stop。
  /// failed/stopped 已表达该实例的结局，释放处理器不再追加另一终态。
  void close() {
    if (_disposed) return;
    final notifyDisposed = !_terminal;
    _disposed = true;
    if (notifyDisposed) {
      _state = WebHostLifecycleState.disposed;
      _failure = null;
    }
    revokeRequests(const WebHostFailure('closed'));
    _documents.clear();
    _seenRequests.clear();
    _requestIdHighWater = 0;
    final handler = _lifecycleHandler;
    _lifecycleHandler = null;
    _messageHandler = null;
    if (notifyDisposed) {
      handler?.call(WebHostLifecycleEvent(instance: instance, state: _state));
    }
  }

  @override
  Future<bool> updateViewport(
    WebHostInstance candidate,
    WebHostViewport viewport,
  ) async {
    if (!owns(candidate) || viewportMethod == null) return false;
    final accepted = await _command(
      viewportMethod!,
      viewportArguments?.call(viewport) ??
          {
            'width': viewport.width,
            'height': viewport.height,
            'devicePixelRatio': viewport.devicePixelRatio,
            'visible': viewport.visible,
          },
    );
    return accepted && owns(candidate);
  }

  @override
  void setMessageHandler(
    WebHostInstance candidate,
    WebHostMessageHandler? handler,
  ) {
    if (!owns(candidate)) return;
    if (!identical(handler, _messageHandler)) {
      revokeRequests(const WebHostFailure('cancelled'));
    }
    _messageHandler = handler;
  }

  bool admits(WebHostMessage message) =>
      _accepting &&
      message.document.instance == instance &&
      (!message.document.isMainFrame || message.document.origin.isNotEmpty) &&
      _documents[message.document.frameId] == message.document &&
      (message.request == null ||
          (_requests[message.request!.requestLeaseId]?.request ==
                  message.request &&
              _requests[message.request!.requestLeaseId]?.document ==
                  message.document &&
              _requests[message.request!.requestLeaseId]?.isCurrent() == true));

  @override
  Future<bool> dispatchMessage(WebHostMessage message) async {
    if (messageMethod == null || !admits(message)) return false;
    final result = await _invoke(
      messageMethod!,
      messageArguments?.call(message) ??
          {
            'eventId': message.eventId,
            'name': message.name,
            'capability': message.capability,
            'payload': message.payload,
          },
    );
    return admits(message) &&
        (messageResultAccepted?.call(result) ?? result == true);
  }

  /// 同一实例的终态只发布一次；恢复须创建新 generation 的适配器。
  void publishLifecycle(
    WebHostLifecycleState state, {
    WebHostFailure? failure,
  }) {
    if (_disposed || !isCurrent() || _terminal) return;
    if (_state == WebHostLifecycleState.stopping &&
        state != WebHostLifecycleState.stopped &&
        state != WebHostLifecycleState.failed &&
        state != WebHostLifecycleState.disposed) {
      return;
    }
    _state = state;
    _failure = failure;
    if (state != WebHostLifecycleState.loading &&
        state != WebHostLifecycleState.ready) {
      revokeRequests(failure ?? const WebHostFailure('stale'));
      _documents.clear();
    }
    _lifecycleHandler?.call(
      WebHostLifecycleEvent(instance: instance, state: state, failure: failure),
    );
  }

  /// Register only an identity supplied by the native host's verified document state.
  bool observeDocument(WebHostDocumentIdentity document) {
    if (!_accepting ||
        document.instance != instance ||
        document.revision < 1 ||
        document.frameId.isEmpty ||
        document.documentLeaseId.isEmpty ||
        document.origin.isEmpty) {
      return false;
    }
    final previous = _documents[document.frameId];
    if (previous != null && previous != document) {
      final active = _requests.values.any(
        (lease) => lease.document == previous && lease.isCurrent(),
      );
      if (active) return false;
    }
    _documents[document.frameId] = document;
    return true;
  }

  void invalidateDocuments({
    String? frameId,
    bool Function(WebHostDocumentIdentity)? where,
  }) {
    for (final lease in _requests.values.toList()) {
      if ((frameId == null || lease.document.frameId == frameId) &&
          (where?.call(lease.document) ?? true)) {
        lease.complete(const WebHostFailure('stale'));
      }
    }
    _documents.removeWhere(
      (id, document) =>
          (frameId == null || id == frameId) && (where?.call(document) ?? true),
    );
  }

  void revokeRequests(WebHostFailure failure) {
    for (final lease in _requests.values.toList()) {
      lease.complete(failure);
    }
  }

  void revokeRequest(
    WebHostDocumentIdentity document,
    WebHostRequestIdentity request,
    WebHostFailure failure,
  ) {
    final lease = _requests[request.requestLeaseId];
    if (lease?.document == document && lease?.request == request) {
      lease!.complete(failure);
    }
  }

  /// 原生租约事件的完整业务信封由宿主解码，params 不替代其余身份及投影字段。
  Future<Object?> handleIncoming(Map<Object?, Object?> raw) async {
    final handler = _messageHandler;
    final decode = decodeMessage;
    if (!_accepting || handler == null || decode == null) {
      throw const WebHostException('unavailable');
    }
    final WebHostMessage message;
    try {
      message = decode(raw);
    } on FormatException {
      throw const WebHostException('invalid_input');
    }
    final request = message.request;
    if (message.document.instance != instance || request == null) {
      throw const WebHostException('stale');
    }
    if (!_accepting ||
        !identical(_messageHandler, handler) ||
        _documents[message.document.frameId] != message.document) {
      throw const WebHostException('stale');
    }
    if (_workBudget._working >= 16) throw const WebHostException('busy');
    if (request.requestId <= _requestIdHighWater) {
      throw const WebHostException('stale');
    }
    if (!_seenRequests.add(request.requestLeaseId)) {
      throw const WebHostException('stale');
    }
    _requestIdHighWater = request.requestId;
    // 请求序号已单调推进并防重放；租约集合仅保留有界滑动窗口，避免长会话触发伪配额上限。
    if (_seenRequests.length > 1024) {
      _seenRequests.remove(_seenRequests.first);
    }
    final previous = _documents[message.document.frameId];
    if (previous != null && previous != message.document) {
      throw const WebHostException('stale');
    }
    final remaining = raw['remainingTimeoutMs'];
    if (remaining != null &&
        (remaining is! int || remaining <= 0 || remaining > 180000)) {
      throw const WebHostException('timeout');
    }
    _documents[message.document.frameId] = message.document;
    final lease = AndroidWebHostMessageLease(
      document: message.document,
      request: request,
      timeout: Duration(milliseconds: remaining is int ? remaining : 179000),
      isCurrent: () =>
          _accepting &&
          identical(_messageHandler, handler) &&
          _documents[message.document.frameId] == message.document,
    );
    _requests[request.requestLeaseId] = lease;
    _workBudget._working++;
    // 撤销及时结束传输等待；底层工作真正退出才归还工作配额。
    final work = Future<Object?>.sync(() => handler(message, lease));
    final guarded = work
        .then<Object?>((result) {
          if (!lease.isCurrent()) throw const WebHostException('stale');
          lease.complete();
          return result;
        })
        .whenComplete(() {
          _workBudget._working--;
          lease.complete();
          if (identical(_requests[request.requestLeaseId], lease)) {
            _requests.remove(request.requestLeaseId);
          }
        });
    return Future.any<Object?>([
      guarded,
      lease.ended.then<Object?>((failure) {
        if (failure != null) throw WebHostException.fromFailure(failure);
        return guarded;
      }),
    ]);
  }

  Future<bool> _command(String method, Map<String, Object?> extra) async =>
      await _invoke(method, extra) == true;

  Future<Object?> _invoke(String method, Map<String, Object?> extra) async {
    try {
      return await invoke(method, {
        ...extra,
        'sessionId': instance.scope.sessionId,
        'epoch': instance.scope.epoch,
        'generation': instance.scope.generation,
      });
    } on MissingPluginException {
      throw const WebHostException('unavailable');
    } on PlatformException catch (error) {
      throw WebHostException(error.code);
    }
  }
}

/// 单调时钟截止时间与撤销通知独立于业务 Future，过期时提交立即失效。
final class AndroidWebHostMessageLease implements WebHostMessageLease {
  AndroidWebHostMessageLease({
    required this.document,
    required this.request,
    required Duration timeout,
    required this._isCurrent,
  }) : _timeout = timeout {
    _timer = Timer(timeout, () => complete(const WebHostFailure('timeout')));
  }

  @override
  final WebHostDocumentIdentity document;
  @override
  final WebHostRequestIdentity request;
  final bool Function() _isCurrent;
  final Duration _timeout;
  final Stopwatch _clock = Stopwatch()..start();
  final _ended = Completer<WebHostFailure?>();
  Timer? _timer;
  bool _complete = false;

  @override
  bool isCurrent() {
    if (_complete) return false;
    if (_clock.elapsed >= _timeout) {
      complete(const WebHostFailure('timeout'));
      return false;
    }
    if (!_isCurrent()) {
      complete(const WebHostFailure('stale'));
      return false;
    }
    return true;
  }

  @override
  Duration get remainingTime =>
      isCurrent() ? _timeout - _clock.elapsed : Duration.zero;
  @override
  Future<WebHostFailure?> get ended => _ended.future;

  void complete([WebHostFailure? failure]) {
    if (_complete) return;
    _complete = true;
    _timer?.cancel();
    _clock.stop();
    _ended.complete(failure);
  }
}
