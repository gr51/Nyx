// 创建 Android 卡片平台视图，并将 Pigeon 控制与事件适配为 Dart 宿主端口。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../storage/strict_json.dart';
import '../android_web_host_adapter.dart';
import '../generated/web_host.g.dart' as web_host;
import '../web_host_port.dart';
import 'background_scripts.dart';
import 'sandbox_assets.dart';
import 'sandbox_initial_data.dart';
import 'sandbox_offline_catalog.dart';
import 'sandbox_projection.dart';
import 'sandbox_script_lease.dart';
import 'sandbox_visible_bounds.dart';

const sandboxSurfaceViewType = 'app.nyx/sandbox_surface';

class AndroidSandboxView extends StatefulWidget {
  const AndroidSandboxView({
    super.key,
    this.interactiveScroll = false,
    required this.onHostCreated,
  });

  /// 帧内存在滚动容器时由卡文档接管指针序列，避免竖向拖动先被聊天列表消费。
  final bool interactiveScroll;
  final ValueChanged<WebHostPort> onHostCreated;

  @override
  State<AndroidSandboxView> createState() => _AndroidSandboxViewState();
}

class _AndroidSandboxViewState extends State<AndroidSandboxView> {
  AndroidSandboxWebHost? _host;
  late final ValueNotifier<bool> _interactiveScroll = ValueNotifier(
    widget.interactiveScroll,
  );
  final Set<int> _activePointers = <int>{};
  bool? _pendingInteractiveScroll;
  Timer? _boundsTimer;
  Rect? _lastBounds;
  WebHostInstance? _lastBoundsInstance;
  bool _samplingBounds = false;
  bool _boundsActive = true;
  int _boundsEpoch = 0;

  @override
  void initState() {
    super.initState();
    _startBoundsSampling();
  }

  @override
  void didUpdateWidget(AndroidSandboxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // PlatformViewLink 只创建一次表面，识别器更新要经平台视图自身的通道下发。
    // 手指仍在屏幕上时延后切换 gestureRecognizers，避免手势序列中途被销毁导致 WebView 丢 ACTION_UP。
    if (oldWidget.interactiveScroll != widget.interactiveScroll) {
      if (_activePointers.isEmpty) {
        _pendingInteractiveScroll = null;
        _interactiveScroll.value = widget.interactiveScroll;
      } else {
        _pendingInteractiveScroll = widget.interactiveScroll;
      }
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
  }

  void _onPointerEnd(int pointer) {
    _activePointers.remove(pointer);
    if (_activePointers.isEmpty && _pendingInteractiveScroll != null) {
      final next = _pendingInteractiveScroll!;
      _pendingInteractiveScroll = null;
      if (_interactiveScroll.value != next) {
        _interactiveScroll.value = next;
      }
    }
  }

  void _startBoundsSampling() {
    // Flutter 的列表裁剪不一定进入 Android getLocalVisibleRect；只在矩形或宿主身份变化后提交。
    _boundsTimer ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      unawaited(_syncVisibleBounds());
    });
  }

  void _stopBoundsSampling() {
    _boundsActive = false;
    _boundsEpoch++;
    _boundsTimer?.cancel();
    _boundsTimer = null;
    _samplingBounds = false;
  }

  @override
  void deactivate() {
    // GlobalKey 搬移期间 mounted 仍为 true，但 inactive 元素不能读取 renderObject。
    _stopBoundsSampling();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _boundsActive = true;
    _lastBounds = null;
    _lastBoundsInstance = null;
    _startBoundsSampling();
  }

  Future<void> _syncVisibleBounds() async {
    if (!mounted || !_boundsActive || _samplingBounds) return;
    final host = _host;
    if (host == null) return;
    final instance = host._sharedInstance;
    if (instance == null) return;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.attached) return;
    final bounds = compatibilityVisibleBounds(render);
    if (bounds == null ||
        bounds.isEmpty ||
        (bounds == _lastBounds && instance == _lastBoundsInstance)) {
      return;
    }
    final epoch = _boundsEpoch;
    _samplingBounds = true;
    try {
      if (await host.setVisibleBounds(bounds) &&
          mounted &&
          _boundsActive &&
          epoch == _boundsEpoch &&
          identical(host, _host) &&
          instance == host._sharedInstance) {
        _lastBounds = bounds;
        _lastBoundsInstance = instance;
      }
    } on WebHostException {
      // 宿主尚未 ready 或旧 scope 已撤销，下次采样只重试布局而不重试业务。
    } finally {
      if (epoch == _boundsEpoch) _samplingBounds = false;
    }
  }

  @override
  void dispose() {
    _stopBoundsSampling();
    _host = null;
    _interactiveScroll.dispose();
    super.dispose();
  }

  static const _baseRecognizers = <Factory<OneSequenceGestureRecognizer>>{
    Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(
      HorizontalDragGestureRecognizer.new,
    ),
  };
  static const _scrollRecognizers = <Factory<OneSequenceGestureRecognizer>>{
    Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(
      HorizontalDragGestureRecognizer.new,
    ),
    // 帧内存在滚动容器时由卡文档接管全部指针序列；只声明拖动识别器会让
    // 原生滚动收到缺少按下阶段的事件而无法滚动。
    Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
  };

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerUp: (event) => _onPointerEnd(event.pointer),
    onPointerCancel: (event) => _onPointerEnd(event.pointer),
    child: PlatformViewLink(
      viewType: sandboxSurfaceViewType,
      surfaceFactory: (context, controller) => ValueListenableBuilder<bool>(
        valueListenable: _interactiveScroll,
        builder: (context, interactiveScroll, _) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: interactiveScroll
              ? _scrollRecognizers
              : _baseRecognizers,
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        ),
      ),
      onCreatePlatformView: (params) {
        final controller =
            PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: sandboxSurfaceViewType,
                layoutDirection: TextDirection.ltr,
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener((id) {
                if (context.mounted) {
                  final host = AndroidSandboxWebHost(id);
                  _host = host;
                  _lastBounds = null;
                  widget.onHostCreated(host);
                }
              })
              ..create();
        return controller;
      },
    ),
  );
}

/// 将 Android Pigeon 合同适配为共享 WebView 宿主端口。
final class AndroidSandboxWebHost
    implements
        WebHostPort,
        WebHostLifecyclePort,
        WebHostViewportPort,
        WebHostMessagePort {
  AndroidSandboxWebHost(int viewId)
    : _viewId = viewId,
      _bindingName = '$viewId',
      _initialData = web_host.NyxSandboxInitialDataApi(
        messageChannelSuffix: '$viewId',
      ),
      _control = web_host.NyxWebHostControlApi(messageChannelSuffix: '$viewId');

  final int _viewId;
  final String _bindingName;
  final web_host.NyxWebHostControlApi _control;
  final web_host.NyxSandboxInitialDataApi _initialData;
  static final _handleRandom = Random.secure();
  final _startingScopes = <WebHostScope>{};
  final _stoppedScopes = <WebHostScope>{};

  AndroidWebHostAdapter? _sharedAdapter;
  WebHostInstance? _sharedInstance;
  WebHostEventHandler? _eventHandler;
  StreamSubscription<web_host.WebHostEventMessage>? _eventSubscription;
  final _workBudget = AndroidWebHostWorkBudget();
  bool _closed = false;
  final Map<String, WebHostScope> _latestScopes = {};
  int _revision = 1;

  web_host.WebHostScopeMessage _scopeMessage(WebHostScope scope) =>
      web_host.WebHostScopeMessage(
        sessionId: scope.sessionId,
        epoch: scope.epoch,
        generation: scope.generation,
      );

  WebHostScope _readScope(web_host.WebHostScopeMessage scope) => (
    sessionId: scope.sessionId,
    epoch: scope.epoch,
    generation: scope.generation,
  );

  WebHostException _commandFailure(web_host.WebHostCommandResult result) {
    final failure = result.failure;
    if (failure == null) return const WebHostException('failed');
    final code = switch (failure.code) {
      web_host.WebHostFailureCode.unavailable => 'unavailable',
      web_host.WebHostFailureCode.busy => 'busy',
      web_host.WebHostFailureCode.stale => 'stale',
      web_host.WebHostFailureCode.invalidInput => 'invalid_input',
      web_host.WebHostFailureCode.inputTooLarge => 'input_too_large',
      web_host.WebHostFailureCode.forbidden => 'forbidden',
      web_host.WebHostFailureCode.limit => 'resource_limit',
      web_host.WebHostFailureCode.timeout => 'timeout',
      web_host.WebHostFailureCode.closed => 'closed',
      web_host.WebHostFailureCode.failed => 'failed',
      web_host.WebHostFailureCode.rendererGone => 'renderer_gone',
      web_host.WebHostFailureCode.notFound => 'not_found',
      web_host.WebHostFailureCode.conflict => 'conflict',
      web_host.WebHostFailureCode.saveFailed => 'save_failed',
      web_host.WebHostFailureCode.denied => 'denied',
    };
    final recovery = switch (failure.recovery) {
      web_host.WebHostRecoveryAction.retry => WebHostRecovery.retry,
      web_host.WebHostRecoveryAction.remount => WebHostRecovery.remount,
      _ => WebHostRecovery.none,
    };
    return WebHostException(code, recovery: recovery);
  }

  bool _matches(WebHostScope expected, web_host.WebHostCommandResult result) =>
      _readScope(result.scope) == expected;

  // Pigeon 在通道未注册时返回 channel-error；与旧 MethodChannel 的
  // MissingPluginException 同义，统一归类为宿主不可用。
  WebHostException _platformFailure(PlatformException error) =>
      WebHostException(
        error.code == 'channel-error' ? 'unavailable' : error.code,
      );

  Future<bool> _accepted(
    WebHostScope scope,
    Future<web_host.WebHostCommandResult> command,
  ) async {
    final web_host.WebHostCommandResult result;
    try {
      result = await command;
    } on PlatformException catch (error) {
      throw _platformFailure(error);
    }
    if (!_matches(scope, result)) throw const WebHostException('stale');
    switch (result.outcome) {
      case web_host.WebHostCommandOutcome.accepted:
        return true;
      case web_host.WebHostCommandOutcome.deferred:
      case web_host.WebHostCommandOutcome.superseded:
      case web_host.WebHostCommandOutcome.cancelled:
        return false;
      case web_host.WebHostCommandOutcome.rejected:
      case web_host.WebHostCommandOutcome.failed:
        throw _commandFailure(result);
    }
  }

  Future<void> _attachEvents() async {
    if (_eventSubscription != null) return;
    _closed = false;
    final subscription = web_host
        .events(instanceName: _bindingName)
        .listen(
          (event) {
            // 脚本执行不能阻塞随后到达的撤销或状态事件。
            unawaited(
              _receiveEvent(event).catchError((Object _) {
                if (event.kind == web_host.WebHostEventKind.scriptRequest) {
                  _rejectEvent(event, const WebHostFailure('failed'));
                }
              }),
            );
          },
          onError: (Object error) {
            if (_closed) return;
            final adapter = _sharedAdapter;
            if (adapter != null) {
              adapter.publishLifecycle(
                WebHostLifecycleState.failed,
                failure: const WebHostFailure('unavailable'),
              );
            }
          },
          cancelOnError: false,
        );
    _eventSubscription = subscription;
  }

  Future<void> _detachEvents() async {
    final subscription = _eventSubscription;
    _eventSubscription = null;
    if (subscription != null) await subscription.cancel();
  }

  Future<void> _closeEvents() async {
    _closed = true;
    await _detachEvents();
  }

  Future<void> _receiveEvent(web_host.WebHostEventMessage event) async {
    if (_closed) return;
    final instance = _sharedInstance;
    final scope = _readScope(event.scope);
    if (instance == null || scope != instance.scope) {
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _rejectEvent(event, const WebHostFailure('stale'));
      }
      return;
    }
    final Map<String, Object?> payload;
    try {
      final decoded = decodeStrictJson(
        utf8.encode(event.payloadJson),
        maxDepth: 256,
      );
      if (decoded is! Map<String, Object?>) throw const FormatException();
      payload = decoded;
    } on FormatException {
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _rejectEvent(event, const WebHostFailure('invalid_input'));
      }
      return;
    }
    final adapter = _sharedAdapter;
    if (event.kind == web_host.WebHostEventKind.state && adapter != null) {
      final state = switch (payload['state']) {
        'ready' => WebHostLifecycleState.ready,
        'failed' => WebHostLifecycleState.failed,
        'loading' => WebHostLifecycleState.loading,
        _ => null,
      };
      if (state != null) {
        final reason = payload['reason'];
        adapter.publishLifecycle(
          state,
          failure: state == WebHostLifecycleState.failed
              ? WebHostFailure(
                  reason is String ? reason : 'failed',
                  recovery: reason == 'renderer_gone'
                      ? WebHostRecovery.remount
                      : WebHostRecovery.none,
                )
              : null,
        );
      }
    }
    if (event.kind == web_host.WebHostEventKind.scriptRequestRevoked &&
        adapter != null) {
      final document = event.request?.document;
      final request = event.request;
      if (document != null && request != null) {
        try {
          final identity = _documentIdentity(instance, document);
          adapter.revokeRequest(
            identity,
            (
              requestId: request.requestId,
              requestLeaseId: request.requestLeaseId,
            ),
            WebHostFailure(switch (event.revocationReason) {
              web_host.WebHostRevocationReason.cancelled => 'cancelled',
              web_host.WebHostRevocationReason.timeout => 'timeout',
              web_host.WebHostRevocationReason.stale => 'stale',
              web_host.WebHostRevocationReason.unavailable => 'unavailable',
              web_host.WebHostRevocationReason.closed => 'closed',
              null => 'stale',
            }),
          );
        } on WebHostException {
          // 原生可能已先行撤销并移除了该租约。
        }
      }
    }
    if (event.kind == web_host.WebHostEventKind.scriptRequest &&
        adapter?.hasMessageHandler == true) {
      try {
        final requestDocument = event.request?.document;
        if (requestDocument == null) {
          throw const WebHostException('stale');
        }
        final identity = _documentIdentity(instance, requestDocument);
        if (!adapter!.observeDocument(identity)) {
          throw const WebHostException('stale');
        }
        final raw = _scriptRequestPayload(event, payload);
        final result = await adapter.handleIncoming(raw);
        _completeEvent(event, result: result);
      } on WebHostException catch (error) {
        _rejectEvent(event, error.failure);
      } on FormatException {
        _rejectEvent(event, const WebHostFailure('invalid_input'));
      }
      return;
    }
    final handler = _eventHandler;
    if (handler == null) {
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _rejectEvent(event, const WebHostFailure('unavailable'));
      }
      return;
    }
    try {
      final result = await handler(
        WebHostEvent(
          scope: scope,
          kind: WebHostEventKind.values[event.kind.index],
          payload: payload,
        ),
      );
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _completeEvent(event, result: result);
      }
    } on WebHostException catch (error) {
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _rejectEvent(event, error.failure);
      }
    } catch (_) {
      if (event.kind == web_host.WebHostEventKind.scriptRequest) {
        _rejectEvent(event, const WebHostFailure('failed'));
      }
    }
  }

  WebHostDocumentIdentity _documentIdentity(
    WebHostInstance instance,
    web_host.WebHostDocumentIdentity document,
  ) => WebHostDocumentIdentity(
    instance: instance,
    revision: document.revision,
    frameId: document.frameId,
    documentUrl: document.documentUrl,
    documentLeaseId: document.documentLeaseId,
    origin: document.origin,
    isMainFrame: document.isMainFrame,
  );

  Map<Object?, Object?> _scriptRequestPayload(
    web_host.WebHostEventMessage event,
    Map<String, Object?> payload,
  ) {
    final request = event.request;
    final document = request?.document;
    if (request == null || document == null) {
      throw const WebHostException('stale');
    }
    return {
      ...payload,
      'sessionId': event.scope.sessionId,
      'epoch': event.scope.epoch,
      'generation': event.scope.generation,
      'id': document.frameId,
      'documentUrl': document.documentUrl,
      'documentLeaseId': document.documentLeaseId,
      'revision': document.revision,
      'requestId': request.requestId,
      'requestLeaseId': request.requestLeaseId,
      'remainingTimeoutMs': event.remainingTimeoutMs,
    };
  }

  /// 身份包含真实平台 viewId；仅启动路径可安装新 scope，旧能力调用不能换绑。
  WebHostInstance sharedInstance(WebHostScope scope) {
    final instance = (scope: scope, instanceId: 'sandbox-$_viewId');
    final previous = _sharedInstance;
    if (previous == instance) return instance;
    final latest = _latestScopes[scope.sessionId];
    if (latest != null &&
        (scope.epoch < latest.epoch ||
            (scope.epoch == latest.epoch &&
                scope.generation <= latest.generation))) {
      return previous != null && previous.scope.sessionId == scope.sessionId
          ? previous
          : (scope: latest, instanceId: 'sandbox-$_viewId');
    }
    if (previous != null &&
        previous.scope.sessionId == scope.sessionId &&
        (scope.epoch < previous.scope.epoch ||
            (scope.epoch == previous.scope.epoch &&
                scope.generation <= previous.scope.generation))) {
      return previous;
    }
    _latestScopes[scope.sessionId] = scope;
    _sharedAdapter?.close();
    _sharedInstance = instance;
    _revision = 1;
    _sharedAdapter = AndroidWebHostAdapter(
      instance: instance,
      invoke: _invokeObject,
      isCurrent: () => _sharedInstance == instance,
      stop: () => stop(scope),
      viewportMethod: 'setViewportHeight',
      viewportArguments: (viewport) => {'height': viewport.height},
      decodeMessage: (raw) => _decodeScriptMessage(instance, raw),
      workBudget: _workBudget,
      messageMethod: 'scriptEvent',
      messageArguments: (message) => {
        'revision': message.document.revision,
        'frameId': message.document.frameId,
        'documentUrl': message.document.documentUrl,
        'documentLeaseId': message.document.documentLeaseId,
        'eventId': message.eventId,
        'event': message.name,
        'listenerId': message.payload['listenerId'],
        'args': message.payload['args'],
      },
    );
    _installEventReceiver();
    return instance;
  }

  AndroidWebHostAdapter? _adapter(WebHostInstance instance) =>
      _sharedInstance == instance ? _sharedAdapter : null;

  bool _ownsScope(WebHostScope scope) => _sharedInstance?.scope == scope;

  WebHostMessage _decodeScriptMessage(
    WebHostInstance instance,
    Map<Object?, Object?> raw,
  ) {
    final identity = readCompatibilityScriptIdentity(raw);
    final method = raw['method'];
    if (identity == null ||
        method is! String ||
        identity.sessionId != instance.scope.sessionId ||
        identity.epoch != instance.scope.epoch ||
        identity.generation != instance.scope.generation ||
        (raw.containsKey('backgroundScriptId')
            ? identity.revision != 1
            : identity.revision != _revision)) {
      throw const WebHostException('stale');
    }
    final uri = Uri.tryParse(identity.documentUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        !RegExp(r'^[0-9a-f-]{36}\.invalid$').hasMatch(uri.host) ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(raw.containsKey('backgroundScriptId')
            ? RegExp(r'^/background/[0-9a-f-]{36}$').hasMatch(uri.path) &&
                  identity.frameId == 'background-${uri.pathSegments.last}'
            : RegExp('^/frame/${RegExp.escape(identity.frameId)}/[1-9][0-9]*\$')
                  .hasMatch(uri.path))) {
      throw const WebHostException('invalid_input');
    }
    return WebHostMessage(
      document: WebHostDocumentIdentity(
        instance: instance,
        revision: identity.revision,
        frameId: identity.frameId,
        documentUrl: identity.documentUrl,
        documentLeaseId: identity.documentLeaseId,
        origin: uri.origin,
        // 原生 relay 核验的是显式挂载的作者子文档，不把它提升为主帧。
        isMainFrame: false,
      ),
      eventId: identity.requestLeaseId,
      name: method,
      capability: method,
      payload: {
        for (final entry in raw.entries) entry.key as String: entry.value,
      },
      request: (
        requestId: identity.requestId,
        requestLeaseId: identity.requestLeaseId,
      ),
    );
  }

  Future<Object?> _invokeObject(
    String method,
    Map<String, Object?> arguments,
  ) async {
    final instance = _sharedInstance;
    if (instance == null) throw const WebHostException('stale');
    final scope = instance.scope;
    final message = _scopeMessage(scope);
    return switch (method) {
      'setViewportHeight' => _accepted(
        scope,
        _control.setViewportHeight(message, arguments['height']! as double),
      ),
      'scriptEvent' => _accepted(
        scope,
        _control.dispatchScriptEvent(
          message,
          web_host.WebHostScriptDeliveryMessage(
            document: _controlDocument(arguments),
            eventId: arguments['eventId']! as String,
            event: arguments['event']! as String,
            listenerId: arguments['listenerId']! as String,
            argsJson: jsonEncode(arguments['args']),
          ),
        ),
      ),
      _ => throw const WebHostException('unsupported'),
    };
  }

  web_host.WebHostDocumentIdentity _controlDocument(
    Map<String, Object?> arguments,
  ) {
    final url = arguments['documentUrl']! as String;
    return web_host.WebHostDocumentIdentity(
      frameId: arguments['frameId']! as String,
      documentUrl: url,
      documentLeaseId: arguments['documentLeaseId']! as String,
      revision: arguments['revision']! as int,
      origin: Uri.parse(url).origin,
      isMainFrame: false,
    );
  }

  @override
  void setEventHandler(WebHostEventHandler? handler) {
    if (!identical(handler, _eventHandler)) {
      _sharedAdapter?.revokeRequests(const WebHostFailure('cancelled'));
    }
    _eventHandler = handler;
    _installEventReceiver();
  }

  void _installEventReceiver() {
    unawaited(_attachEvents());
    return;
  }

  @override
  void setLifecycleHandler(
    WebHostInstance instance,
    WebHostLifecycleHandler? handler,
  ) => _adapter(instance)?.setLifecycleHandler(instance, handler);

  @override
  Future<bool> suspend(WebHostInstance instance) =>
      _adapter(instance)?.suspend(instance) ?? Future.value(false);

  @override
  Future<bool> resume(WebHostInstance instance) =>
      _adapter(instance)?.resume(instance) ?? Future.value(false);

  @override
  Future<void> disposeInstance(WebHostInstance instance) async {
    final adapter = _adapter(instance);
    if (adapter == null) return;
    await adapter.disposeInstance(instance);
    if (_sharedInstance == instance) await _closeEvents();
  }

  /// 仅可信 Flutter 布局可调用，脚本方法集合中不暴露此通道。
  Future<bool> setVisibleBounds(Rect bounds) async {
    final instance = _sharedInstance;
    if (instance == null || _closed) return false;
    return _accepted(
      instance.scope,
      _control.setVisibleBounds(
        _scopeMessage(instance.scope),
        bounds.top,
        bounds.height,
        bounds.width,
      ),
    );
  }

  @override
  Future<bool> updateViewport(
    WebHostInstance instance,
    WebHostViewport viewport,
  ) {
    if (viewport.width != 0 ||
        viewport.devicePixelRatio != 1 ||
        !viewport.visible ||
        viewport.height < 1) {
      return Future.value(false);
    }
    return _adapter(instance)?.updateViewport(instance, viewport) ??
        Future.value(false);
  }

  @override
  void setMessageHandler(
    WebHostInstance instance,
    WebHostMessageHandler? handler,
  ) => _adapter(instance)?.setMessageHandler(instance, handler);

  @override
  Future<bool> dispatchMessage(WebHostMessage message) {
    if (message.request != null ||
        message.payload['listenerId'] is! String ||
        message.payload['args'] is! List) {
      return Future.value(false);
    }
    return _sharedAdapter?.dispatchMessage(message) ?? Future.value(false);
  }

  web_host.WebHostFailureMessage _failureMessage(WebHostFailure failure) =>
      web_host.WebHostFailureMessage(
        code: switch (failure.code) {
          'unavailable' => web_host.WebHostFailureCode.unavailable,
          'busy' => web_host.WebHostFailureCode.busy,
          'stale' => web_host.WebHostFailureCode.stale,
          'invalid' ||
          'invalid_input' => web_host.WebHostFailureCode.invalidInput,
          'input_too_large' => web_host.WebHostFailureCode.inputTooLarge,
          'forbidden' => web_host.WebHostFailureCode.forbidden,
          'limit' || 'resource_limit' => web_host.WebHostFailureCode.limit,
          'timeout' => web_host.WebHostFailureCode.timeout,
          'closed' => web_host.WebHostFailureCode.closed,
          'renderer_gone' => web_host.WebHostFailureCode.rendererGone,
          'not_found' => web_host.WebHostFailureCode.notFound,
          'conflict' => web_host.WebHostFailureCode.conflict,
          'save_failed' => web_host.WebHostFailureCode.saveFailed,
          'denied' => web_host.WebHostFailureCode.denied,
          _ => web_host.WebHostFailureCode.failed,
        },
        recovery: switch (failure.recovery) {
          WebHostRecovery.retry => web_host.WebHostRecoveryAction.retry,
          WebHostRecovery.remount => web_host.WebHostRecoveryAction.remount,
          WebHostRecovery.none => web_host.WebHostRecoveryAction.none,
        },
      );

  void _completeEvent(web_host.WebHostEventMessage event, {Object? result}) {
    final request = event.request;
    // 订阅关闭后仍须回执在途请求，否则原生只能等到自己的租约超时。
    if (request == null) return;
    final encoded = jsonEncode(result);
    unawaited(
      _control
          .completeScriptRequest(
            web_host.WebHostScriptReplyMessage(
              scope: event.scope,
              request: request,
              outcome: web_host.WebHostReplyOutcome.completed,
              resultJson: encoded,
            ),
          )
          .catchError(
            (_) => web_host.WebHostCommandResult(
              scope: event.scope,
              outcome: web_host.WebHostCommandOutcome.failed,
              failure: web_host.WebHostFailureMessage(
                code: web_host.WebHostFailureCode.failed,
              ),
            ),
          ),
    );
  }

  void _rejectEvent(
    web_host.WebHostEventMessage event,
    WebHostFailure failure,
  ) {
    final request = event.request;
    if (request == null) return;
    unawaited(
      _control
          .completeScriptRequest(
            web_host.WebHostScriptReplyMessage(
              scope: event.scope,
              request: request,
              outcome: web_host.WebHostReplyOutcome.failed,
              failure: _failureMessage(failure),
            ),
          )
          .catchError(
            (_) => web_host.WebHostCommandResult(
              scope: event.scope,
              outcome: web_host.WebHostCommandOutcome.failed,
              failure: web_host.WebHostFailureMessage(
                code: web_host.WebHostFailureCode.failed,
              ),
            ),
          ),
    );
  }

  static bool? _cachedSupportsBackgroundScripts;

  @override
  Future<bool> supportsBackgroundScripts() async {
    final cached = _cachedSupportsBackgroundScripts;
    if (cached != null) return cached;
    final supported = SandboxBackgroundScriptSet.supports({
      'backgroundScriptProtocol':
          (await _control.getCapabilities()).backgroundScriptProtocol,
    });
    _cachedSupportsBackgroundScripts = supported;
    return supported;
  }

  @override
  Future<bool> start(
    WebHostScope scope, {
    required SandboxProjection projection,
    required SandboxAssets assets,
    required bool externalResourcesEnabled,
    String? bridgeScript,
    String initialDataJson = '{}',
    Set<String>? enabledScriptMethods,
    SandboxBackgroundScriptSet? backgroundScriptSet,
    List<String> backgroundScripts = const [],
  }) async {
    final instance = sharedInstance(scope);
    if (instance.scope != scope ||
        _sharedInstance != instance ||
        _sharedAdapter?.owns(instance) != true ||
        _stoppedScopes.contains(scope) ||
        !_startingScopes.add(scope)) {
      return false;
    }
    final adapter = _sharedAdapter!;
    bool current() =>
        _sharedInstance == instance &&
        adapter.owns(instance) &&
        !_closed &&
        !_stoppedScopes.contains(scope);
    final handle = bridgeScript == null
        ? null
        : List.generate(
            16,
            (_) => _handleRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
    var started = false;
    try {
      adapter.publishLifecycle(WebHostLifecycleState.loading);
      await _attachEvents();
      final startScripts =
          backgroundScriptSet?.scripts ??
          [
            for (var index = 0; index < backgroundScripts.length; index++)
              SandboxBackgroundScript(
                id: 'legacy-$index',
                content: backgroundScripts[index],
                module: true,
              ),
          ];
      if (handle != null) {
        await _stageInitialData(scope, handle, initialDataJson, current);
      }
      if (!current()) throw const WebHostException('stale');
      final result = await _control
          .start(
            web_host.WebHostStartRequest(
              scope: _scopeMessage(scope),
              frames: [
                for (final frame in projection.frames)
                  web_host.WebHostFrameMessage(
                    id: frame.messageId,
                    document: frame.document,
                    selection: frame.selection,
                    variablesJson: frame.variablesJson,
                    messageIndex: frame.messageIndex,
                  ),
              ],
              assets: [
                for (final entry in assets.files.entries)
                  web_host.WebHostAssetMessage(
                    path: entry.key,
                    bytes: entry.value,
                  ),
              ],
              aliases: assets.aliases,
              scriptAssets: [
                for (final entry in assets.scriptManifest.entries)
                  web_host.WebHostScriptAssetMessage(
                    name: entry.name,
                    mime: entry.mime,
                    version: entry.version,
                    licenseId: entry.licenseId,
                    sha256: entry.sha256Hex,
                    // 随包离线脚本由原生 AssetManager 进程级缓存直读，跳过每次 1MB+ Pigeon IPC 拷贝。
                    bytes: isCompatibilityBundledModule(entry)
                        ? Uint8List(0)
                        : entry.bytes,
                    aliases: entry.aliases,
                  ),
              ],
              externalResourcesEnabled: externalResourcesEnabled,
              enabledScriptMethods:
                  enabledScriptMethods?.toList(growable: false) ?? const [],
              backgroundScripts: [
                for (final script in startScripts)
                  web_host.WebHostBackgroundScriptMessage(
                    id: script.id,
                    content: script.content,
                    initialDataJson: jsonEncode(script.initialData),
                    module: script.module,
                  ),
              ],
              bridgeScript: bridgeScript,
              initialDataHandle: handle,
              backgroundScriptProtocol: backgroundScriptSet == null ? null : 1,
              backgroundScriptsRevision: backgroundScriptSet == null ? null : 1,
              forwardStaticClickHandlers:
                  bridgeScript == null && projection.forwardStaticClickHandlers,
            ),
          )
          .timeout(const Duration(seconds: 15));
      if (!_matches(scope, result)) throw const WebHostException('stale');
      final accepted = await _accepted(scope, Future.value(result));
      if (!current()) return false;
      if (!accepted) {
        adapter.publishLifecycle(
          WebHostLifecycleState.failed,
          failure: const WebHostFailure('failed'),
        );
      }
      started = accepted;
      return accepted;
    } on WebHostException catch (error) {
      if (_sharedInstance == instance) {
        adapter.publishLifecycle(
          WebHostLifecycleState.failed,
          failure: error.failure,
        );
      }
      rethrow;
    } on MissingPluginException {
      final error = const WebHostException('unavailable');
      if (_sharedInstance == instance) {
        adapter.publishLifecycle(
          WebHostLifecycleState.failed,
          failure: error.failure,
        );
      }
      throw error;
    } on PlatformException catch (platformError) {
      final error = _platformFailure(platformError);
      if (_sharedInstance == instance) {
        adapter.publishLifecycle(
          WebHostLifecycleState.failed,
          failure: error.failure,
        );
      }
      throw error;
    } on FormatException {
      throw const WebHostException('invalid_input');
    } finally {
      _startingScopes.remove(scope);
      if (!started) {
        _stoppedScopes.add(scope);
        try {
          await _control
              .stop(_scopeMessage(scope))
              .timeout(const Duration(seconds: 15));
        } on Object {
          // 关闭实例会同步撤销原生资源及尚未提交的文件。
        }
      }
      if (handle != null) {
        // 成功 start 已认领文件；abort 只回收尚未认领或中途失败的传输。
        try {
          await _initialData
              .abort(_scopeMessage(scope), handle)
              .timeout(const Duration(seconds: 15));
        } on Object {
          // 平台实例已释放时，原生 unregister 负责清理相同 scope 的文件。
        }
      }
    }
  }

  Future<void> _stageInitialData(
    WebHostScope scope,
    String handle,
    String source,
    bool Function() current,
  ) async {
    final encoded = encodeSandboxInitialData(source);
    final totalBytes = encoded.length;
    final message = _scopeMessage(scope);
    void check() {
      if (!current()) throw const WebHostException('stale');
    }

    Future<void> accept(Future<web_host.WebHostCommandResult> command) async {
      if (!await _accepted(scope, command)) {
        throw const WebHostException('unavailable');
      }
      check();
    }

    check();
    await accept(
      _initialData
          .begin(message, handle, totalBytes)
          .timeout(const Duration(seconds: 30)),
    );
    var offset = 0;
    for (final chunk in sandboxInitialDataByteChunks(encoded)) {
      check();
      await accept(
        _initialData
            .append(message, handle, offset, chunk)
            .timeout(const Duration(seconds: 30)),
      );
      offset += chunk.length;
    }
    if (offset != totalBytes) throw const WebHostException('invalid_input');
    check();
    await accept(_initialData.commit(message, handle));
  }

  @override
  Future<void> stop(WebHostScope scope) async {
    _stoppedScopes.add(scope);
    final instance = _sharedInstance;
    if (instance?.scope != scope) return;
    final adapter = _sharedAdapter;
    adapter?.publishLifecycle(WebHostLifecycleState.stopping);
    try {
      await _accepted(scope, _control.stop(_scopeMessage(scope)));
    } finally {
      if (_sharedInstance == instance) {
        adapter?.publishLifecycle(WebHostLifecycleState.stopped);
        await _detachEvents();
      }
    }
  }

  @override
  Future<bool> syncProjection(
    WebHostScope scope, {
    required int revision,
    required SandboxProjection projection,
    String? bridgeScript,
  }) async {
    if (_sharedInstance?.scope != scope || revision <= _revision) {
      return false;
    }
    _sharedAdapter?.invalidateDocuments(
      where: (document) =>
          !Uri.parse(document.documentUrl).path.startsWith('/background/'),
    );
    _revision = revision;
    final accepted = await _accepted(
      scope,
      _control.syncProjection(
        web_host.WebHostProjectionRequest(
          scope: _scopeMessage(scope),
          revision: revision,
          frames: [
            for (final frame in projection.frames)
              web_host.WebHostFrameMessage(
                id: frame.messageId,
                document: frame.document,
                selection: frame.selection,
                variablesJson: frame.variablesJson,
                messageIndex: frame.messageIndex,
              ),
          ],
          bridgeScript: bridgeScript,
        ),
      ),
    );
    return accepted && _sharedInstance?.scope == scope && _revision == revision;
  }

  @override
  Future<bool> syncScriptState(
    WebHostScope scope, {
    required Map<String, Object?> state,
    required String bridgeScript,
  }) async {
    final instance = _sharedInstance;
    if (instance?.scope != scope) return false;
    final accepted = await _accepted(
      scope,
      _control.syncScriptState(
        _scopeMessage(scope),
        jsonEncode(state),
        bridgeScript,
      ),
    );
    return accepted && _sharedInstance == instance;
  }

  @override
  Future<WebHostBackgroundActivation> setBackgroundScriptsActive(
    WebHostScope scope,
    bool active,
  ) async {
    if (_sharedInstance?.scope != scope) {
      return WebHostBackgroundActivation.rejected;
    }
    final result = await _control.setBackgroundScriptsActive(
      _scopeMessage(scope),
      active,
    );
    if (_sharedInstance?.scope != scope || _readScope(result.scope) != scope) {
      return WebHostBackgroundActivation.superseded;
    }
    if (result.outcome == web_host.WebHostCommandOutcome.rejected ||
        result.outcome == web_host.WebHostCommandOutcome.failed) {
      throw _commandFailure(result);
    }
    return switch (result.outcome) {
      web_host.WebHostCommandOutcome.accepted =>
        WebHostBackgroundActivation.applied,
      web_host.WebHostCommandOutcome.deferred =>
        WebHostBackgroundActivation.deferred,
      web_host.WebHostCommandOutcome.superseded =>
        WebHostBackgroundActivation.superseded,
      web_host.WebHostCommandOutcome.cancelled ||
      web_host.WebHostCommandOutcome.rejected ||
      web_host.WebHostCommandOutcome.failed =>
        WebHostBackgroundActivation.rejected,
    };
  }

  @override
  Future<bool> dispatchScriptEvent(
    WebHostScope scope,
    WebHostScriptDelivery event,
  ) async {
    if (!_ownsScope(scope)) return false;
    final url = event.documentUrl;
    final document = web_host.WebHostDocumentIdentity(
      frameId: event.frameId,
      documentUrl: url,
      documentLeaseId: event.documentLeaseId,
      revision: event.revision,
      origin: Uri.parse(url).origin,
      isMainFrame: false,
    );
    final result = await _control.dispatchScriptEvent(
      _scopeMessage(scope),
      web_host.WebHostScriptDeliveryMessage(
        document: document,
        eventId: event.eventId,
        event: event.event,
        listenerId: event.listenerId,
        argsJson: jsonEncode(event.args),
      ),
    );
    if (_readScope(result.scope) != scope) {
      throw const WebHostException('stale');
    }
    return result.outcome == web_host.WebHostCommandOutcome.accepted &&
        _ownsScope(scope);
  }

  @override
  Future<bool> changeFrame(
    WebHostScope scope,
    String id, {
    required bool rebuild,
  }) async {
    if (_sharedInstance?.scope != scope) return false;
    _sharedAdapter?.invalidateDocuments(frameId: id);
    final result = await _accepted(
      scope,
      rebuild
          ? _control.rebuildFrame(_scopeMessage(scope), id)
          : _control.destroyFrame(_scopeMessage(scope), id),
    );
    return result && _sharedInstance?.scope == scope;
  }

  @override
  Future<bool> setViewportHeight(WebHostScope scope, double height) async {
    if (!_ownsScope(scope) || !height.isFinite || height < 1) {
      return false;
    }
    final accepted = await _accepted(
      scope,
      _control.setViewportHeight(_scopeMessage(scope), height),
    );
    return accepted && _ownsScope(scope);
  }

  @override
  Future<WebHostFrameMeasurement?> measureFrame(
    WebHostScope scope,
    String id,
  ) async {
    if (!_ownsScope(scope)) return null;
    final result = await _control.measureFrame(_scopeMessage(scope), id);
    if (!_ownsScope(scope) || _readScope(result.result.scope) != scope) {
      return null;
    }
    if (result.result.outcome != web_host.WebHostCommandOutcome.accepted) {
      if (result.result.outcome == web_host.WebHostCommandOutcome.failed ||
          result.result.outcome == web_host.WebHostCommandOutcome.rejected) {
        throw _commandFailure(result.result);
      }
      return null;
    }
    final height = result.height;
    final viewport = result.viewportHeight;
    if (height == null || viewport == null) {
      return null;
    }
    return (height: height, viewportHeight: viewport);
  }
}
