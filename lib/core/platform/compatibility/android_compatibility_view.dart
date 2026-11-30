// 创建 Android 卡片平台视图，并把既有原生通道适配为 Dart 宿主端口。
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../android_web_host_adapter.dart';
import '../web_host_lifecycle.dart';
import '../web_host_port.dart';
import 'background_scripts.dart';
import 'compatibility_assets.dart';
import 'compatibility_projection.dart';
import 'compatibility_script_lease.dart';

const compatibilitySurfaceViewType = 'app.nyx/compatibility_surface';

class AndroidCompatibilityView extends StatelessWidget {
  const AndroidCompatibilityView({
    super.key,
    required this.gestureRecognizers,
    required this.onHostCreated,
  });

  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;
  final ValueChanged<WebHostPort> onHostCreated;

  @override
  Widget build(BuildContext context) => PlatformViewLink(
    viewType: compatibilitySurfaceViewType,
    surfaceFactory: (context, controller) => AndroidViewSurface(
      controller: controller as AndroidViewController,
      gestureRecognizers: gestureRecognizers,
      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
    ),
    onCreatePlatformView: (params) {
      final controller = PlatformViewsService.initExpensiveAndroidView(
        id: params.id,
        viewType: compatibilitySurfaceViewType,
        layoutDirection: TextDirection.ltr,
        creationParamsCodec: const StandardMessageCodec(),
        onFocus: () => params.onFocusChanged(true),
      )
        ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
        ..addOnPlatformViewCreatedListener((id) {
          if (context.mounted) onHostCreated(AndroidCompatibilityWebHost(id));
        })
        ..create();
      return controller;
    },
  );
}

/// 将现有 Android 通道的字段和错误转换留在平台适配层。
final class AndroidCompatibilityWebHost
    implements WebHostPort, WebHostLifecyclePort, WebHostViewportPort, WebHostMessagePort {
  AndroidCompatibilityWebHost(int viewId)
    : _viewId = viewId,
      _channel = MethodChannel('$compatibilitySurfaceViewType/$viewId');

  final int _viewId;
  final MethodChannel _channel;

  AndroidWebHostAdapter? _sharedAdapter;
  WebHostInstance? _sharedInstance;
  WebHostEventHandler? _eventHandler;
  final _workBudget = AndroidWebHostWorkBudget();
  int _revision = 1;

  /// 身份包含真实平台 viewId；仅启动路径可安装新 scope，旧能力调用不能换绑。
  WebHostInstance sharedInstance(WebHostScope scope) {
    final instance = (scope: scope, instanceId: 'compatibility-$_viewId');
    final previous = _sharedInstance;
    if (previous == instance) return instance;
    if (previous != null &&
        scope.sessionId == previous.scope.sessionId &&
        (scope.epoch < previous.scope.epoch ||
            (scope.epoch == previous.scope.epoch &&
                scope.generation <= previous.scope.generation))) {
      return previous;
    }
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

  WebHostMessage _decodeScriptMessage(
    WebHostInstance instance,
    Map<Object?, Object?> raw,
  ) {
    final identity = readCompatibilityScriptIdentity(raw);
    final method = raw['method'];
    if (identity == null || method is! String ||
        identity.sessionId != instance.scope.sessionId ||
        identity.epoch != instance.scope.epoch ||
        identity.generation != instance.scope.generation ||
        identity.revision != _revision) {
      throw const WebHostException('stale');
    }
    final uri = Uri.tryParse(identity.documentUrl);
    if (uri == null || uri.scheme != 'https' ||
        !RegExp(r'^[0-9a-f-]{36}\.invalid$').hasMatch(uri.host) ||
        uri.hasPort || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
        !RegExp('^/frame/${RegExp.escape(identity.frameId)}/[1-9][0-9]*\$').hasMatch(uri.path)) {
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
      payload: {for (final entry in raw.entries) entry.key as String: entry.value},
      request: (requestId: identity.requestId, requestLeaseId: identity.requestLeaseId),
    );
  }

  Future<Object?> _invokeObject(
    String method,
    Map<String, Object?> arguments,
  ) => _invoke<Object?>(method, arguments);

  @override
  void setEventHandler(WebHostEventHandler? handler) {
    if (!identical(handler, _eventHandler)) {
      _sharedAdapter?.revokeRequests(const WebHostFailure('cancelled'));
    }
    _eventHandler = handler;
    _installEventReceiver();
  }

  void _installEventReceiver() {
    _channel.setMethodCallHandler((call) async {
      final kind = switch (call.method) {
        'state' => WebHostEventKind.state,
        'diagnostics' => WebHostEventKind.diagnostics,
        'cardAction' => WebHostEventKind.cardAction,
        'scriptRequest' => WebHostEventKind.scriptRequest,
        'scriptRequestRevoked' => WebHostEventKind.scriptRequestRevoked,
        'backgroundScriptState' => WebHostEventKind.backgroundScriptState,
        _ => null,
      };
      if (kind == null) return null;
      final payload = call.arguments;
      final sessionId = payload is Map ? payload['sessionId'] : null;
      final epoch = payload is Map ? payload['epoch'] : null;
      final generation = payload is Map ? payload['generation'] : null;
      final instance = _sharedInstance;
      if (payload is! Map<Object?, Object?> ||
          sessionId is! String || epoch is! int || generation is! int ||
          instance == null || instance.scope !=
              (sessionId: sessionId, epoch: epoch, generation: generation)) {
        if (kind == WebHostEventKind.scriptRequest) throw PlatformException(code: 'stale');
        return null;
      }
      try {
        final adapter = _sharedAdapter;
        if (kind == WebHostEventKind.state && adapter != null) {
          final state = switch (payload['state']) {
            'ready' => WebHostLifecycleState.ready,
            'failed' => WebHostLifecycleState.failed,
            'loading' => WebHostLifecycleState.loading,
            _ => null,
          };
          if (state != null) {
            adapter.publishLifecycle(state, failure: state == WebHostLifecycleState.failed
                ? WebHostFailure(
                    payload['reason'] is String ? payload['reason'] as String : 'failed',
                    recovery: payload['reason'] == 'renderer_gone'
                        ? WebHostRecovery.remount
                        : WebHostRecovery.none,
                  )
                : null);
          }
        }
        if (kind == WebHostEventKind.scriptRequestRevoked && adapter != null && instance != null) {
          final identity = readCompatibilityScriptIdentity(payload);
          if (identity != null) {
            // 撤销仍须匹配完整文档，不能仅凭 requestId 影响另一帧。
            final message = _decodeScriptMessage(instance, {...payload, 'method': 'revoked'});
            adapter.revokeRequest(message.document, message.request!,
                WebHostFailure(payload['reason'] is String ? payload['reason'] as String : 'stale'));
          }
        }
        if (kind == WebHostEventKind.scriptRequest && adapter?.hasMessageHandler == true) {
          return await adapter!.handleIncoming(payload);
        }
        final handler = _eventHandler;
        if (handler == null) {
          if (kind == WebHostEventKind.scriptRequest) throw const WebHostException('unavailable');
          return null;
        }
        return await handler(WebHostEvent(
          scope: (sessionId: sessionId, epoch: epoch, generation: generation),
          kind: kind,
          payload: payload,
        ));
      } on WebHostException catch (error) {
        throw PlatformException(code: error.code);
      } on FormatException {
        throw PlatformException(code: 'invalid_input');
      }
    });
  }

  @override
  void setLifecycleHandler(WebHostInstance instance, WebHostLifecycleHandler? handler) =>
      _adapter(instance)?.setLifecycleHandler(instance, handler);

  @override
  Future<bool> suspend(WebHostInstance instance) =>
      _adapter(instance)?.suspend(instance) ?? Future.value(false);

  @override
  Future<bool> resume(WebHostInstance instance) =>
      _adapter(instance)?.resume(instance) ?? Future.value(false);

  @override
  Future<void> disposeInstance(WebHostInstance instance) =>
      _adapter(instance)?.disposeInstance(instance) ?? Future<void>.value();

  @override
  Future<bool> updateViewport(WebHostInstance instance, WebHostViewport viewport) {
    if (viewport.height < 1 || viewport.height > 8192) return Future.value(false);
    return _adapter(instance)?.updateViewport(instance, viewport) ?? Future.value(false);
  }

  @override
  void setMessageHandler(WebHostInstance instance, WebHostMessageHandler? handler) =>
      _adapter(instance)?.setMessageHandler(instance, handler);

  @override
  Future<bool> dispatchMessage(WebHostMessage message) {
    if (message.request != null || message.payload['listenerId'] is! String ||
        message.payload['args'] is! List) return Future.value(false);
    return _sharedAdapter?.dispatchMessage(message) ?? Future.value(false);
  }

  static Map<String, Object> _scope(WebHostScope scope) => {
    'sessionId': scope.sessionId,
    'epoch': scope.epoch,
    'generation': scope.generation,
  };

  Future<T?> _invoke<T>(String method, Map<String, Object?> arguments) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const WebHostException('unavailable');
    } on PlatformException catch (error) {
      throw WebHostException(error.code);
    }
  }

  @override
  Future<bool> supportsBackgroundScripts() async =>
      CompatibilityBackgroundScriptSet.supports(
        await _invoke<Object?>('getCapabilities', const {}),
      );

  @override
  Future<bool> start(
    WebHostScope scope, {
    required CompatibilityProjection projection,
    required CompatibilityAssets assets,
    required bool externalResourcesEnabled,
    String? bridgeScript,
    Set<String>? enabledScriptMethods,
    CompatibilityBackgroundScriptSet? backgroundScriptSet,
    List<String> backgroundScripts = const [],
  }) async {
    final instance = sharedInstance(scope);
    if (instance.scope != scope ||
        _sharedInstance != instance ||
        _sharedAdapter?.owns(instance) != true) {
      return false;
    }
    final adapter = _sharedAdapter!;
    adapter.publishLifecycle(WebHostLifecycleState.loading);
    try {
      final accepted = await _invoke<Object?>('start', {
        ..._scope(scope),
        'frames': [for (final frame in projection.frames) frame.toPlatform()],
        ...assets.toStartArguments(scriptsEnabled: bridgeScript != null),
        if (externalResourcesEnabled) 'externalResourcesEnabled': true,
        if (bridgeScript != null) ...{
          'scriptsEnabled': true,
          'bridgeScript': bridgeScript,
          if (enabledScriptMethods != null)
            'enabledMethods': enabledScriptMethods.toList(growable: false),
          if (backgroundScriptSet != null)
            ...backgroundScriptSet.toStartArguments()
          else if (backgroundScripts.isNotEmpty)
            'backgroundScripts': backgroundScripts,
        },
      }) == true;
      if (_sharedInstance != instance) return false;
      if (!accepted) adapter.publishLifecycle(WebHostLifecycleState.failed, failure: const WebHostFailure('failed'));
      return accepted;
    } on WebHostException catch (error) {
      if (_sharedInstance == instance) {
        adapter.publishLifecycle(WebHostLifecycleState.failed, failure: error.failure);
      }
      rethrow;
    } catch (_) {
      if (_sharedInstance == instance) {
        adapter.publishLifecycle(
          WebHostLifecycleState.failed,
          failure: const WebHostFailure('failed'),
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> stop(WebHostScope scope) async {
    final instance = _sharedInstance;
    if (instance?.scope != scope) return;
    final adapter = _sharedAdapter;
    adapter?.publishLifecycle(WebHostLifecycleState.stopping);
    await _invoke<void>('stop', _scope(scope));
    if (_sharedInstance == instance) {
      adapter?.publishLifecycle(WebHostLifecycleState.stopped);
    }
  }

  @override
  Future<bool> syncProjection(
    WebHostScope scope, {
    required int revision,
    required CompatibilityProjection projection,
    String? bridgeScript,
  }) async {
    if (_sharedInstance?.scope != scope || revision <= _revision) return false;
    _sharedAdapter?.invalidateDocuments();
    _revision = revision;
    final accepted = await _invoke<Object?>('syncProjection', {
      ..._scope(scope),
      'revision': revision,
      if (bridgeScript != null) 'bridgeScript': bridgeScript,
      'frames': [for (final frame in projection.frames) frame.toPlatform()],
    }) == true;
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
    final accepted = await _invoke<Object?>('syncScriptState', {
      ..._scope(scope),
      'state': state,
      'bridgeScript': bridgeScript,
    }) == true;
    return accepted && _sharedInstance == instance;
  }

  @override
  Future<WebHostBackgroundActivation> setBackgroundScriptsActive(
    WebHostScope scope,
    bool active,
  ) async {
    if (_sharedInstance?.scope != scope) return WebHostBackgroundActivation.rejected;
    final result = await _invoke<Object?>('setBackgroundScriptsActive', {
      ..._scope(scope),
      'active': active,
    });
    if (_sharedInstance?.scope != scope) return WebHostBackgroundActivation.superseded;
    return switch (result) {
      'applied' => WebHostBackgroundActivation.applied,
      'deferred' => WebHostBackgroundActivation.deferred,
      'superseded' => WebHostBackgroundActivation.superseded,
      _ => WebHostBackgroundActivation.rejected,
    };
  }

  @override
  Future<bool> dispatchScriptEvent(
    WebHostScope scope,
    WebHostScriptDelivery event,
  ) async =>
      await _invoke<bool>('scriptEvent', {
        ..._scope(scope),
        'revision': event.revision,
        'frameId': event.frameId,
        'documentUrl': event.documentUrl,
        'documentLeaseId': event.documentLeaseId,
        'eventId': event.eventId,
        'event': event.event,
        'listenerId': event.listenerId,
        'args': event.args,
      }) ==
      true;

  @override
  Future<bool> changeFrame(
    WebHostScope scope,
    String id, {
    required bool rebuild,
  }) async {
    if (_sharedInstance?.scope != scope) return false;
    _sharedAdapter?.invalidateDocuments(frameId: id);
    final accepted = await _invoke<Object?>(rebuild ? 'rebuildFrame' : 'destroyFrame', {
      ..._scope(scope),
      'id': id,
    }) == true;
    return accepted && _sharedInstance?.scope == scope;
  }

  @override
  Future<bool> setViewportHeight(WebHostScope scope, double height) async =>
      await _invoke<Object?>('setViewportHeight', {
        ..._scope(scope),
        'height': height,
      }) ==
      true;

  @override
  Future<WebHostFrameMeasurement?> measureFrame(
    WebHostScope scope,
    String id,
  ) async {
    final result = await _invoke<Object?>('measureFrame', {
      ..._scope(scope),
      'id': id,
    });
    if (result is! Map || result.length != 2) return null;
    final height = result['height'];
    final viewport = result['viewportHeight'];
    if (height is! num || viewport is! num) return null;
    return (height: height.toDouble(), viewportHeight: viewport.toDouble());
  }
}
