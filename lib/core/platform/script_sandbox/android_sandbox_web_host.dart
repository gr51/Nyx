// 将 Android Pigeon 合同适配为共享 WebView 宿主端口，管理事件流、初始数据分片与生命周期控制。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../storage/strict_json.dart';
import '../android_web_host_adapter.dart';
import '../generated/web_host.g.dart' as web_host;
import '../web_host_port.dart';
import 'android_sandbox_protocol_codec.dart';
import 'background_scripts.dart';
import 'sandbox_assets.dart';
import 'sandbox_initial_data.dart';
import 'sandbox_offline_catalog.dart';
import 'sandbox_projection.dart';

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

  /// 当前已绑定的活跃宿主实例；供平台视图布局采样比对使用。
  WebHostInstance? get activeInstance => _sharedInstance;

  bool _matches(WebHostScope expected, web_host.WebHostCommandResult result) =>
      decodeWebHostScope(result.scope) == expected;

  Future<bool> _accepted(
    WebHostScope scope,
    Future<web_host.WebHostCommandResult> command,
  ) async {
    final web_host.WebHostCommandResult result;
    try {
      result = await command;
    } on PlatformException catch (error) {
      throw decodeWebHostPlatformFailure(error);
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
        throw decodeWebHostCommandFailure(result);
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
    final scope = decodeWebHostScope(event.scope);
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
          final identity = decodeWebHostDocumentIdentity(instance, document);
          adapter.revokeRequest(
            identity,
            (
              requestId: request.requestId,
              requestLeaseId: request.requestLeaseId,
            ),
            decodeWebHostRevocationFailure(event.revocationReason),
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
        final identity = decodeWebHostDocumentIdentity(
          instance,
          requestDocument,
        );
        if (!adapter!.observeDocument(identity)) {
          throw const WebHostException('stale');
        }
        final raw = buildSandboxScriptRequestPayload(event, payload);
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
      decodeMessage: (raw) => decodeSandboxScriptMessage(
        instance,
        raw,
        currentRevision: _revision,
      ),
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

  Future<Object?> _invokeObject(
    String method,
    Map<String, Object?> arguments,
  ) async {
    final instance = _sharedInstance;
    if (instance == null) throw const WebHostException('stale');
    final scope = instance.scope;
    final message = encodeWebHostScope(scope);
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
            document: encodeSandboxControlDocument(arguments),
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
        encodeWebHostScope(instance.scope),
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
              failure: encodeWebHostFailure(failure),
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
              scope: encodeWebHostScope(scope),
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
      final error = decodeWebHostPlatformFailure(platformError);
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
              .stop(encodeWebHostScope(scope))
              .timeout(const Duration(seconds: 15));
        } on Object {
          // 关闭实例会同步撤销原生资源及尚未提交的文件。
        }
      }
      if (handle != null) {
        // 成功 start 已认领文件；abort 只回收尚未认领或中途失败的传输。
        try {
          await _initialData
              .abort(encodeWebHostScope(scope), handle)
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
    final message = encodeWebHostScope(scope);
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
      await _accepted(scope, _control.stop(encodeWebHostScope(scope)));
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
          scope: encodeWebHostScope(scope),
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
        encodeWebHostScope(scope),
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
      encodeWebHostScope(scope),
      active,
    );
    if (_sharedInstance?.scope != scope ||
        decodeWebHostScope(result.scope) != scope) {
      return WebHostBackgroundActivation.superseded;
    }
    if (result.outcome == web_host.WebHostCommandOutcome.rejected ||
        result.outcome == web_host.WebHostCommandOutcome.failed) {
      throw decodeWebHostCommandFailure(result);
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
      encodeWebHostScope(scope),
      web_host.WebHostScriptDeliveryMessage(
        document: document,
        eventId: event.eventId,
        event: event.event,
        listenerId: event.listenerId,
        argsJson: jsonEncode(event.args),
      ),
    );
    if (decodeWebHostScope(result.scope) != scope) {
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
          ? _control.rebuildFrame(encodeWebHostScope(scope), id)
          : _control.destroyFrame(encodeWebHostScope(scope), id),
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
      _control.setViewportHeight(encodeWebHostScope(scope), height),
    );
    return accepted && _ownsScope(scope);
  }

  @override
  Future<WebHostFrameMeasurement?> measureFrame(
    WebHostScope scope,
    String id,
  ) async {
    if (!_ownsScope(scope)) return null;
    final result = await _control.measureFrame(encodeWebHostScope(scope), id);
    if (!_ownsScope(scope) ||
        decodeWebHostScope(result.result.scope) != scope) {
      return null;
    }
    if (result.result.outcome != web_host.WebHostCommandOutcome.accepted) {
      if (result.result.outcome == web_host.WebHostCommandOutcome.failed ||
          result.result.outcome == web_host.WebHostCommandOutcome.rejected) {
        throw decodeWebHostCommandFailure(result.result);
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
