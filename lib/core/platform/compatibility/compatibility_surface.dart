// 管理单会话卡片面的租约、动态投影、点击提案和释放。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../web_host_port.dart';
import 'android_compatibility_view.dart' show AndroidCompatibilityWebHost;
import 'background_scripts.dart';
import 'compatibility_action.dart';
import 'compatibility_assets.dart';
import 'compatibility_failure.dart';
import 'compatibility_projection.dart';
import 'compatibility_script_lease.dart';

export 'android_compatibility_view.dart' show compatibilitySurfaceViewType;
export 'background_scripts.dart'
    show CompatibilityBackgroundScript, CompatibilityBackgroundScriptSet;
export 'compatibility_script_lease.dart'
    show
        CompatibilityScriptIdentity,
        CompatibilityScriptLease,
        CompatibilityScriptRevocation;

enum CompatibilitySurfaceState { detached, loading, ready, failed, disposed }

/// 已经绑定当前投影文档的请求；业务宿主仍须检查用户授权与保存租约。
typedef CompatibilityScriptRequest = Future<Object?> Function(
  CompatibilityFrame frame,
  String documentId,
  String method,
  Map<String, Object?> params,
  bool Function() isCurrent,
);

/// 可观察撤销的宿主回调；同时提供两个回调时只调用此回调。
typedef CompatibilityLeasedScriptRequest = Future<Object?> Function(
  CompatibilityFrame frame,
  String documentId,
  String method,
  Map<String, Object?> params,
  CompatibilityScriptLease lease,
);

/// 由真实脚本请求绑定的文档身份。宿主事件只能投递到该身份对应的 live frame。
typedef CompatibilityScriptEventDocumentIdentity = ({
  String sessionId,
  int epoch,
  int generation,
  String frameId,
  String documentUrl,
  int revision,
  String documentLeaseId,
});

/// 后台请求只携带通用脚本身份；兼容语义由插件宿主解释。
typedef CompatibilityBackgroundScriptRequest = Future<Object?> Function(
  CompatibilityBackgroundScript script,
  String method,
  Map<String, Object?> params,
  CompatibilityScriptLease lease,
);

typedef _ScriptDocument = ({String url, String leaseId});

final class _ScriptFrameGate {
  _ScriptDocument? document;
  _ScriptDocument? retired;
  bool blocked = false;
  bool changing = false;

  bool admits(_ScriptDocument candidate) =>
      !blocked &&
      (document == null || document == candidate) &&
      retired?.url != candidate.url &&
      retired?.leaseId != candidate.leaseId;
}

class CompatibilityDocumentStatus {
  const CompatibilityDocumentStatus({
    required this.messageId,
    this.issues = const [],
    this.height,
    this.interactiveScroll = false,
  });
  final String messageId;
  final List<CompatibilityDocumentIssue> issues;
  final double? height;
  final bool interactiveScroll;
}

class CompatibilityFrameMeasurement {
  const CompatibilityFrameMeasurement({
    required this.height,
    required this.viewportHeight,
  });
  final double height;
  final double viewportHeight;
}

enum CompatibilityBackgroundScriptStatus { ready, failed, timeout }

/// 保留旧探针返回类型；真实会话面不再构造或公开合成镜像。
class CompatibilityFakeMirror {
  const CompatibilityFakeMirror({
    required this.mode,
    required this.counter,
    required this.messageCount,
  });
  final String mode;
  final int counter;
  final int messageCount;
}

bool _alwaysVisible() => true;

class CompatibilitySurface {
  CompatibilitySurface({
    required this.sessionId,
    required this.epoch,
    required CompatibilityProjection projection,
    required this.assets,
    required this.isCurrent,
    this.onAction,
    this.buildBridgeScript,
    this.readScriptState,
    this.onScriptRequest,
    this.onLeasedScriptRequest,
    this.onBackgroundScriptRequest,
    this.onSystemUiChanged,
    this.onReloadRequested,
    this.externalResourcesEnabled = false,
    List<String> backgroundScripts = const [],
    this.backgroundScriptSet,
    this.backgroundScriptsInitiallyActive = true,
    this.isBackgroundScriptsVisible = _alwaysVisible,
    Set<String> enabledScriptMethods = const {},
    // ignore: prefer_initializing_formals
  }) : _projection = projection,
       backgroundScripts = List.unmodifiable(backgroundScripts),
       enabledScriptMethods = Set.unmodifiable({
         if (onLeasedScriptRequest != null)
           for (final method in optionalScriptMethods.keys)
             if (enabledScriptMethods.contains(method)) method,
       }) {
    if (!isCompatibilityIdentifier(sessionId) ||
        epoch < 0 ||
        epoch > 9007199254740991 ||
        (backgroundScriptSet != null &&
            (!_scriptsEnabled || this.backgroundScripts.isNotEmpty))) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
  }

  final String sessionId;
  final int epoch;
  final CompatibilityAssets assets;
  final bool Function() isCurrent;
  final ValueChanged<CompatibilityAction>? onAction;
  final String Function()? buildBridgeScript;
  final Map<String, Object?> Function()? readScriptState;
  final CompatibilityScriptRequest? onScriptRequest;
  final CompatibilityLeasedScriptRequest? onLeasedScriptRequest;
  final CompatibilityBackgroundScriptRequest? onBackgroundScriptRequest;

  /// 系统选择器或确认窗口暂时接管焦点，调用方保留原文档等待结果。
  final ValueChanged<bool>? onSystemUiChanged;
  final VoidCallback? onReloadRequested;
  final bool externalResourcesEnabled;
  final List<String> backgroundScripts;

  /// 显式请求独立后台文档，不会降级成在每个消息文档中注入源码。
  final CompatibilityBackgroundScriptSet? backgroundScriptSet;
  final bool backgroundScriptsInitiallyActive;
  final bool Function() isBackgroundScriptsVisible;

  /// 仅由受信任宿主显式启用；固定传输方法映射到能力键，不读取作者参数。
  /// 必须使用带撤销通知的宿主回调。放行不替代业务授权或取消工作接线。
  static const optionalScriptMethods = <String, String>{
    // Runtime-native requests are admitted only when the trusted business host
    // reports the corresponding method as available or partial.
    'state.persist': 'state.persist',
    'chat.messages.get': 'chat.messages.get',
    'chat.draft.get': 'chat.draft.get',
    'chat.draft.set': 'chat.draft.set',
    'chat.messages.set': 'chat.messages.set',
    'chat.messages.create': 'chat.messages.create',
    'chat.messages.delete': 'chat.messages.delete',
    'chat.messages.rotate': 'chat.messages.rotate',
    'vars.get': 'vars.get',
    'vars.replace': 'vars.replace',
    'resource.worldbook.get': 'resource.worldbook.get',
    'resource.worldbook.document': 'resource.worldbook.document',
    'resource.worldbook.replace': 'resource.worldbook.replace',
    'resource.worldbook.entries': 'resource.worldbook.entries',
    'resource.worldbook.settings': 'resource.worldbook.settings',
    'resource.worldbook.settings.set': 'resource.worldbook.settings.set',
    'resource.worldbook.character': 'resource.worldbook.character',
    'resource.worldbook.names': 'resource.worldbook.names',
    'resource.worldbook.characterNames': 'resource.worldbook.characterNames',
    'resource.worldbook.chatName': 'resource.worldbook.chatName',
    'resource.worldbook.globalNames': 'resource.worldbook.globalNames',
    'character.get': 'character.get',
    'persona.get': 'persona.get',
    'preset.get': 'preset.get',
    'session.resources': 'session.resources',
    'resource.document': 'resource.document',
    'commands.execute': 'commands.execute',
    'generation.start': 'generation.start',
    'generation.raw': 'generation.raw',
    'generation.cancel': 'generation.cancel',
    'storage.entries.set': 'storage.entries.set',
    'storage.entries.remove': 'storage.entries.remove',
    'storage.entries.clear': 'storage.entries.clear',
    'storage.entries.reset': 'storage.entries.reset',
    // Event adapter methods are authorized only when a real host provides them.
    'event.subscribe': 'event.subscribe',
    'event.unsubscribe': 'event.unsubscribe',
    'event.emit': 'event.emit',
    'event.emitAndWait': 'event.emitAndWait',
    'event.ack': 'event.ack',
    'prompt.inject': 'prompt.inject',
    'script.buttons.set': 'script.buttons.set',
    // Older trusted callers may still opt into the legacy method vocabulary.
    'generate.start': 'generation.start',
    'generate.raw': 'generation.raw',
    'generate.cancel': 'generation.cancel',
    'slash.trigger': 'commands.execute',
  };
  final Set<String> enabledScriptMethods;

  bool get _scriptsEnabled =>
      buildBridgeScript != null &&
      (onScriptRequest != null || onLeasedScriptRequest != null);
  String _bridgeSource() {
    final value = buildBridgeScript!();
    const limit = 2 * 1024 * 1024;
    if (value.isEmpty ||
        value.length > limit ||
        utf8.encode(value).length > limit) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    return value;
  }

  CompatibilityProjection _projection;
  CompatibilityProjection? _sent;
  CompatibilityProjection? _scriptProjection;
  static final _scriptWorkBudget = CompatibilityScriptWorkBudget();
  final _scriptLeases = CompatibilityScriptLeaseRegistry(
    workBudget: _scriptWorkBudget,
  );
  final _scriptFrames = <String, _ScriptFrameGate>{};
  final _frameReloadMounts = <String, int>{};
  final _backgroundFrames =
      <String, ({String scriptId, int mount, _ScriptFrameGate gate})>{};
  final _backgroundStatuses = <String, CompatibilityBackgroundScriptStatus>{};
  final _backgroundDocuments = <String, String>{};
  final _backgroundMounts = <String, int>{};
  final _retiredBackgroundMounts = <String, int>{};
  static final _leases = <String, CompatibilitySurface>{};
  final _state = ValueNotifier(CompatibilitySurfaceState.detached);
  final _diagnosticRevision = ValueNotifier(0);
  final _backgroundStatusRevision = ValueNotifier(0);
  bool _backgroundScriptsActiveWanted = false;
  int _backgroundRequestSerial = 0;
  ValueListenable<CompatibilitySurfaceState> get state => _state;
  ValueListenable<int> get diagnosticRevision => _diagnosticRevision;
  ValueListenable<int> get backgroundStatusRevision =>
      _backgroundStatusRevision;
  Map<String, CompatibilityBackgroundScriptStatus>
  get backgroundScriptStatuses => Map.unmodifiable(_backgroundStatuses);
  List<CompatibilityDocumentStatus> documents = const [];
  CompatibilityIssue? failure;
  WebHostPort? _host;
  WebHostInstance? _hostInstance;
  Future<void>? _teardown;
  Future<bool>? _syncing;
  Future<bool>? _scriptSync;
  Future<void> _hostSyncTail = Future<void>.value();
  String? _sentScriptState;
  int _generation = 0;
  int _revision = 1;
  int _sentRevision = 0;
  bool _disposed = false;
  bool _starting = false;

  bool get _current => !_disposed && _host != null && isCurrent();
  bool get _ready =>
      _current && _state.value == CompatibilitySurfaceState.ready;
  bool get _canAttach =>
      !_disposed && _host == null && !_starting && isCurrent();
  WebHostScope get _scope =>
      (sessionId: sessionId, epoch: epoch, generation: _generation);

  /// 兼容已有调用；聊天生产入口直接提供已创建视图的宿主端口。
  Future<bool> attach(int viewId) async {
    if (!_canAttach) return false;
    if (viewId < 0) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return _attachHost(AndroidCompatibilityWebHost(viewId));
  }

  Future<bool> attachHost(WebHostPort host) async {
    if (!_canAttach) return false;
    return _attachHost(host);
  }

  Future<bool> _attachHost(WebHostPort host) async {
    // 同一视图重绑前必须等旧订阅撤销完成，否则旧取消会清掉新订阅的入站处理器。
    final teardown = _teardown;
    if (teardown != null) {
      await teardown;
      _teardown = null;
    }
    if (!_canAttach) return false;
    if (_leases.containsKey(sessionId)) {
      failure = CompatibilityIssue.busy;
      _state.value = CompatibilitySurfaceState.failed;
      return false;
    }
    _leases[sessionId] = this;
    _backgroundScriptsActiveWanted =
        backgroundScriptSet != null &&
        backgroundScriptsInitiallyActive &&
        isBackgroundScriptsVisible();
    _host = host;
    host.setEventHandler((event) => _receive(host, event));
    return _start();
  }

  void _bindSharedHost(WebHostPort host, WebHostScope scope) {
    // 真实 viewId 由平台适配器提供，不能用会话 ID 冒充实例 ID。
    if (host is! AndroidCompatibilityWebHost) return;
    final instance = host.sharedInstance(scope);
    _hostInstance = instance;
    host.setLifecycleHandler(instance, (event) {
      if (!identical(host, _host) || event.instance != _hostInstance) return;
      if (event.state == WebHostLifecycleState.failed ||
          event.state == WebHostLifecycleState.suspended ||
          event.state == WebHostLifecycleState.stopping ||
          event.state == WebHostLifecycleState.stopped ||
          event.state == WebHostLifecycleState.disposed) {
        _scriptLeases.revokeAll(CompatibilityScriptRevocation.unavailable);
      }
    });
    if (!_scriptsEnabled) return;
    host.setMessageHandler(instance, (message, lease) async {
      if (!identical(host, _host) ||
          message.document.instance != _hostInstance ||
          message.document.instance.scope != _scope ||
          lease == null ||
          lease.document != message.document ||
          lease.request != message.request ||
          !lease.isCurrent()) {
        throw const WebHostException('stale');
      }
      // 完整信封包含 messageIndex、selection 和原生剩余截止时间；不从 params 补身份。
      return _scriptRequest(message.payload, sharedLease: lease);
    });
  }

  /// 加载中也记录最新投影；串行合并快速变化，不能让迟到的旧正文覆盖新回复。
  Future<bool> replaceProjection(CompatibilityProjection projection) {
    if (_disposed || !isCurrent()) return Future.value(false);
    _projection = projection;
    final scriptProjection = _scriptProjection;
    if (scriptProjection != null) {
      try {
        if (!scriptProjection.sameAs(projection)) {
          for (final id in _scriptFrames.keys) {
            _scriptLeases.revokeAll(
              CompatibilityScriptRevocation.stale,
              frameId: id,
            );
          }
        }
      } on CompatibilityException catch (error) {
        _fail(error.issue);
        return Future.value(false);
      }
    }
    if (!_ready) {
      return Future.value(_state.value != CompatibilitySurfaceState.failed);
    }
    return _sync();
  }

  /// 记录会话的启停意图；不可见时接受延期不等于已挂载。
  Future<bool> setBackgroundScriptsActive(bool active) async {
    if (!_scriptsEnabled || backgroundScriptSet == null || !_current) {
      return false;
    }
    _backgroundScriptsActiveWanted = active;
    if (!active) _revokeBackgroundFrames();
    if (!_ready) return _state.value != CompatibilitySurfaceState.failed;

    // 不等启用回执才发送停用。原生按通道顺序收取意图并串行更新帧。
    final request = ++_backgroundRequestSerial;
    final generation = _generation;
    final host = _host!;
    bool live() =>
        _ready && generation == _generation && identical(host, _host);
    var issue = CompatibilityIssue.unavailable;
    try {
      Future<WebHostBackgroundActivation>? response;
      await _serializeHostSync(() async {
        if (!live() || request != _backgroundRequestSerial) return;
        // 只将发送排在投影/状态之后；不占住更新门等待启用回执，停用意图仍可立即跟进。
        response = host
            .setBackgroundScriptsActive(_scope, active)
            .timeout(const Duration(seconds: 10));
      });
      final pending = response;
      if (pending == null) return live();
      final result = await pending;
      if (result != WebHostBackgroundActivation.rejected) return live();
    } on WebHostException catch (error) {
      issue = _issue(error.code);
    } on TimeoutException {
      // 超时仅能影响当前请求，不能让迟到的回执停掉已恢复的会话。
    }
    if (!live()) return false;
    if (request != _backgroundRequestSerial) return true;
    _fail(issue);
    return false;
  }

  void _revokeBackgroundFrames({String? url}) {
    for (final entry in _backgroundFrames.entries.toList()) {
      if (url != null && entry.value.gate.document?.url != url) continue;
      entry.value.gate.blocked = true;
      _scriptLeases.revokeAll(
        CompatibilityScriptRevocation.stale,
        frameId: entry.key,
      );
      _backgroundFrames.remove(entry.key);
    }
  }

  void _clearBackgroundStatuses() {
    _backgroundStatuses.clear();
    _backgroundDocuments.clear();
    _backgroundMounts.clear();
  }

  /// 原生投影与变量同步共享更新门；按发送顺序串行，避免 ready 后互相触发 busy。
  /// 每个调用在出队时仍须核对宿主/代次，不把等待中的旧工作交给新文档。
  Future<T> _serializeHostSync<T>(Future<T> Function() send) {
    final result = _hostSyncTail.then((_) => send());
    _hostSyncTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  /// 与投影版本分开：正文不变时仍刷新变量/消息镜像，不重建 iframe 或重置输入。
  /// 仅脚本宿主重绑后的宿主恢复同步可允许快照 revision 回退。
  Future<bool> syncScriptState({bool allowRevisionRollback = false}) {
    if (!_scriptsEnabled || readScriptState == null || !_ready) {
      return Future.value(false);
    }
    final pending = _scriptSync;
    if (pending != null) return pending;
    final generation = _generation;
    final host = _host!;
    final completion = Completer<bool>();
    _scriptSync = completion.future;
    unawaited(() async {
      var accepted = true;
      try {
        accepted = await _serializeHostSync(() async {
          if (!_ready || generation != _generation || !identical(host, _host)) {
            return false;
          }
          while (_ready && generation == _generation) {
            // 排队期间可能已有更新；只在获得更新门后读取最新快照。
            final state = readScriptState!();
            final encoded = jsonEncode(state);
            if (encoded == _sentScriptState) break;
            if (encoded.length > 1024 * 1024 ||
                utf8.encode(encoded).length > 1024 * 1024) {
              throw const CompatibilityException(
                CompatibilityIssue.inputTooLarge,
              );
            }
            final acceptedByHost = await host
                .syncScriptState(
                  _scope,
                  state: allowRevisionRollback
                      ? {...state, 'allowRevisionRollback': true}
                      : state,
                  bridgeScript: _bridgeSource(),
                )
                .timeout(const Duration(seconds: 10));
            if (!_ready || generation != _generation || !acceptedByHost) {
              return false;
            }
            _sentScriptState = encoded;
          }
          return true;
        });
      } catch (_) {
        accepted = false;
        if (_current && generation == _generation) {
          _fail(CompatibilityIssue.failed);
        }
      } finally {
        if (identical(_scriptSync, completion.future)) _scriptSync = null;
        completion.complete(accepted);
      }
    }());
    return completion.future;
  }

  Future<bool> _sync() {
    final running = _syncing;
    if (running != null) return running;
    final completion = Completer<bool>();
    final generation = _generation;
    final host = _host!;
    _syncing = completion.future;
    unawaited(() async {
      var accepted = true;
      try {
        accepted = await _serializeHostSync(() async {
          if (!_ready || generation != _generation || !identical(host, _host)) {
            return false;
          }
          while (_ready &&
              generation == _generation &&
              !(_sent?.sameAs(_projection) ?? false)) {
            final projection = _projection;
            final revision = ++_revision;
            _useScriptProjection(projection);
            final acceptedByHost = await host
                .syncProjection(
                  _scope,
                  revision: revision,
                  projection: projection,
                  bridgeScript: _scriptsEnabled ? _bridgeSource() : null,
                )
                .timeout(const Duration(seconds: 15));
            if (!_ready || _generation != generation || !acceptedByHost) {
              if (_ready && _generation == generation) {
                _fail(CompatibilityIssue.failed);
              }
              return false;
            }
            _sent = projection;
            _sentRevision = revision;
          }
          return true;
        });
      } on CompatibilityException catch (error) {
        accepted = false;
        if (_current && generation == _generation) _fail(error.issue);
      } on WebHostException catch (error) {
        accepted = false;
        if (_current && generation == _generation) _fail(_issue(error.code));
      } on TimeoutException {
        accepted = false;
        if (_current && generation == _generation) {
          _fail(CompatibilityIssue.unavailable);
        }
      } finally {
        if (identical(_syncing, completion.future)) _syncing = null;
        completion.complete(accepted);
      }
    }());
    return completion.future;
  }

  Future<bool> _start() async {
    if (!_current || _starting) return false;
    _starting = true;
    final generation = ++_generation;
    _frameReloadMounts.clear();
    final host = _host!;
    final scope = _scope;
    _bindSharedHost(host, scope);
    bool live() => _current && generation == _generation;
    try {
      _retiredBackgroundMounts.clear();
      _clearBackgroundStatuses();
      _scriptLeases.beginGeneration(generation);
      final projection = _projection;
      _revision = 1;
      _sent = projection;
      _sentRevision = _revision;
      _useScriptProjection(projection);
      failure = null;
      documents = const [];
      _backgroundStatusRevision.value++;
      if (!live()) return false;
      _state.value = CompatibilitySurfaceState.loading;
      if (!live()) return false;
      final scriptSet = backgroundScriptSet;
      if (scriptSet != null) {
        final supported = await host.supportsBackgroundScripts().timeout(
          const Duration(seconds: 15),
        );
        if (!live()) return false;
        if (!supported) {
          throw const CompatibilityException(CompatibilityIssue.unavailable);
        }
      }
      final bridgeScript = _scriptsEnabled ? _bridgeSource() : null;
      if (!live()) return false;
      final accepted = await host
          .start(
            scope,
            projection: projection,
            assets: assets,
            externalResourcesEnabled: externalResourcesEnabled,
            bridgeScript: bridgeScript,
            enabledScriptMethods: bridgeScript == null
                ? null
                : {..._scriptMethods, ...enabledScriptMethods},
            backgroundScriptSet: scriptSet,
            backgroundScripts: backgroundScripts,
          )
          .timeout(const Duration(seconds: 15));
      if (!live()) {
        if (accepted) unawaited(host.stop(scope).catchError((Object _) {}));
        return false;
      }
      if (!accepted) _fail(CompatibilityIssue.failed);
      return accepted &&
          live() &&
          _state.value != CompatibilitySurfaceState.failed;
    } on CompatibilityException catch (error) {
      if (_current && generation == _generation) _fail(error.issue);
      return false;
    } on WebHostException catch (error) {
      if (_current && generation == _generation) _fail(_issue(error.code));
      return false;
    } on TimeoutException {
      if (_current && generation == _generation) {
        _fail(CompatibilityIssue.unavailable);
      }
      return false;
    } on StateError {
      if (_current && generation == _generation) {
        _fail(CompatibilityIssue.unavailable);
      }
      return false;
    } finally {
      if (generation == _generation) {
        _starting = false;
        if (_ready) unawaited(_sync());
      }
    }
  }

  void _fail(CompatibilityIssue issue) {
    final host = _host;
    final scope = _scope;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.unavailable);
    failure = issue;
    _state.value = CompatibilitySurfaceState.failed;
    if (host != null) unawaited(host.stop(scope).catchError((Object _) {}));
  }

  void _useScriptProjection(CompatibilityProjection projection) {
    for (final id in _scriptFrames.keys) {
      _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale, frameId: id);
    }
    _scriptProjection = _scriptsEnabled ? projection : null;
    _scriptFrames.clear();
  }

  static final _backgroundDocumentUrl = RegExp(
    r'^https://[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.invalid/background/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static const _backgroundEventKeys = {
    'sessionId',
    'epoch',
    'generation',
    'documentKind',
    'id',
    'revision',
    'documentUrl',
    'mount',
    'state',
  };

  Future<Object?> _receive(WebHostPort host, WebHostEvent event) async {
    final value = event.payload;
    final kind = event.kind;
    if (!identical(host, _host) || event.scope != _scope) {
      if (kind == WebHostEventKind.scriptRequest) {
        throw const WebHostException('stale');
      }
      return null;
    }
    if (kind == WebHostEventKind.state && value['state'] == 'system_ui') {
      if (!_disposed && value['active'] is bool) {
        onSystemUiChanged?.call(value['active']! as bool);
      }
      return null;
    }
    if (kind == WebHostEventKind.scriptRequestRevoked) {
      _scriptRequestRevoked(value);
      return null;
    }
    if (kind == WebHostEventKind.backgroundScriptState) {
      _receiveBackgroundScriptState(value);
      return null;
    }
    if (!_current) {
      _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
      if (kind == WebHostEventKind.scriptRequest) {
        throw const WebHostException('stale');
      }
      return null;
    }
    if (kind == WebHostEventKind.state) {
      if (value['state'] == 'reload_requested' && _ready) {
        onReloadRequested?.call();
      } else if (value['state'] == 'ready' &&
          _state.value == CompatibilitySurfaceState.loading) {
        _state.value = CompatibilitySurfaceState.ready;
        if (!_ready || event.scope != _scope || !identical(host, _host)) {
          return null;
        }
        unawaited(_sync());
        unawaited(syncScriptState());
        if (backgroundScriptSet != null) {
          unawaited(setBackgroundScriptsActive(_backgroundScriptsActiveWanted));
        }
      } else if (value['state'] == 'failed') {
        _fail(
          _issue(
            value['reason'] is String ? value['reason'] as String : 'failed',
          ),
        );
      }
    } else if (kind == WebHostEventKind.diagnostics) {
      final encoded = value['frames'];
      if (encoded is! String ||
          encoded.length > 32768 ||
          value['revision'] != _revision) {
        return null;
      }
      try {
        final decoded = jsonDecode(encoded);
        if (decoded is! List || decoded.length > 16) return null;
        final next = <CompatibilityDocumentStatus>[];
        final reloads = <String>[];
        for (final frame in decoded) {
          if (frame is! Map ||
              frame['id'] is! String ||
              frame['issues'] is! List) {
            return null;
          }
          final id = frame['id'] as String;
          if (!_knownFrame(id)) continue;
          final reloadUrl = frame['reloadUrl'];
          final reloadMount = frame['reloadMount'];
          final gate = _scriptFrames[id];
          // 刷新只认平台报告的当前文档，且同一/更旧 mount 不重复重建。
          if (_scriptsEnabled &&
              reloadUrl is String &&
              reloadMount is int &&
              reloadMount > (_frameReloadMounts[id] ?? 0) &&
              reloadMount <= 9007199254740991 &&
              _isCurrentFrameUrl(id, reloadUrl) &&
              gate?.changing != true &&
              gate?.blocked != true &&
              gate?.retired?.url != reloadUrl &&
              (gate?.document == null || gate!.document!.url == reloadUrl)) {
            _frameReloadMounts[id] = reloadMount;
            reloads.add(id);
          }
          final rawHeight = frame['height'];
          final height =
              rawHeight is num &&
                  rawHeight.isFinite &&
                  rawHeight >= 1 &&
                  rawHeight <= 32768
              ? rawHeight.toDouble()
              : null;
          next.add(
            CompatibilityDocumentStatus(
              messageId: id,
              height: height,
              interactiveScroll: frame['interactiveScroll'] == true,
              issues: List.unmodifiable([
                for (final issue in frame['issues'] as List)
                  if (issue == 'missing_resource')
                    CompatibilityDocumentIssue.missingResource
                  else if (issue == 'unsupported_document')
                    CompatibilityDocumentIssue.unsupportedDocument
                  else if (issue == 'layout_overflow')
                    CompatibilityDocumentIssue.layoutOverflow
                  else if (issue == 'load_failed')
                    CompatibilityDocumentIssue.loadFailed
                  else if (issue == 'script_failed')
                    CompatibilityDocumentIssue.scriptFailed,
              ]),
            ),
          );
        }
        documents = List.unmodifiable(next);
        _diagnosticRevision.value++;
        for (final id in reloads) {
          unawaited(rebuildFrame(id));
        }
      } on FormatException {
        // 诊断不携带正文，损坏的非必要报告直接丢弃。
      }
    } else if (kind == WebHostEventKind.cardAction) {
      _proposeAction(value);
    } else if (kind == WebHostEventKind.scriptRequest) {
      return _scriptRequest(value);
    }
    return null;
  }

  static const _scriptMethods = {
    'state.flush',
    'chat.get',
    'chat.messages.get',
    'chat.set',
    'chat.messages.set',
    'vars.get',
    'vars.set',
    'worldbook.entries',
    'worldbook.get',
    'worldbook.replace',
    'worldbook.settings',
    'worldbook.character',
    'worldbook.globalNames',
    'character.get',
    'persona.get',
    'preset.get',
    'session.resources',
    'commands.execute',
    'storage.set',
    'storage.remove',
    'storage.clear',
    'storage.reset',
  };

  void _receiveBackgroundScriptState(Map<Object?, Object?> value) {
    if ((!_ready && value['state'] != 'revoked') ||
        !_scriptsEnabled ||
        backgroundScriptSet == null ||
        value['sessionId'] != sessionId ||
        value['epoch'] != epoch ||
        value['generation'] != _generation ||
        value.length != _backgroundEventKeys.length ||
        !value.keys.every(_backgroundEventKeys.contains) ||
        value['documentKind'] != 'background') {
      return;
    }
    final id = value['id'];
    final revision = value['revision'];
    final documentUrl = value['documentUrl'];
    final mount = value['mount'];
    final rawState = value['state'];
    if (id is! String ||
        revision is! int ||
        mount is! int ||
        mount < 1 ||
        documentUrl is! String ||
        documentUrl.length > 512 ||
        !_backgroundDocumentUrl.hasMatch(documentUrl) ||
        rawState is! String) {
      return;
    }
    final script = backgroundScriptSet!.scripts
        .where((candidate) => candidate.id == id)
        .firstOrNull;
    if (script == null || revision != 1) return;
    final previousUrl = _backgroundDocuments[id];
    final previousMount = _backgroundMounts[id];
    if (rawState == 'revoked' ||
        rawState == 'failed' ||
        rawState == 'timeout') {
      _revokeBackgroundFrames(url: documentUrl);
    }
    if (rawState == 'revoked') {
      _retiredBackgroundMounts.update(
        id,
        (previous) => mount > previous ? mount : previous,
        ifAbsent: () => mount,
      );
      if (previousUrl == documentUrl && previousMount == mount) {
        _backgroundDocuments.remove(id);
        _backgroundMounts.remove(id);
        _backgroundStatuses.remove(id);
        _backgroundStatusRevision.value++;
      }
      return;
    }
    final status = switch (rawState) {
      'ready' => CompatibilityBackgroundScriptStatus.ready,
      'failed' => CompatibilityBackgroundScriptStatus.failed,
      'timeout' => CompatibilityBackgroundScriptStatus.timeout,
      _ => null,
    };
    if (status == null ||
        mount <= (_retiredBackgroundMounts[id] ?? 0) ||
        (previousUrl != null &&
            (previousUrl != documentUrl || mount <= (previousMount ?? 0)))) {
      return;
    }
    // native 可见性恢复会自主挂载；有效 scope/mount 的终态无需等待 Dart ACK。
    if (!_backgroundScriptsActiveWanted ||
        mount <= (_retiredBackgroundMounts[id] ?? 0)) {
      return;
    }
    _backgroundDocuments[id] = documentUrl;
    _backgroundMounts[id] = mount;
    _backgroundStatuses[id] = status;
    _backgroundStatusRevision.value++;
  }

  void _scriptRequestRevoked(Map<Object?, Object?> value) {
    final identity = readCompatibilityScriptIdentity(value);
    if (identity == null) return;
    final reason = switch (value['reason']) {
      'cancelled' => CompatibilityScriptRevocation.cancelled,
      'timeout' => CompatibilityScriptRevocation.timeout,
      'stale' => CompatibilityScriptRevocation.stale,
      'unavailable' => CompatibilityScriptRevocation.unavailable,
      'closed' => CompatibilityScriptRevocation.closed,
      _ => null,
    };
    if (reason != null) _scriptLeases.revoke(identity, reason);
  }

  Future<Object?> _scriptRequest(
    Map<Object?, Object?> value, {
    WebHostMessageLease? sharedLease,
  }) async {
    if (value.containsKey('backgroundScriptId')) {
      return _backgroundScriptRequest(value, sharedLease: sharedLease);
    }
    final identity = readCompatibilityScriptIdentity(value);
    final index = value['messageIndex'];
    final selection = value['selection'];
    final method = value['method'];
    final params = value['params'];
    final remainingTimeoutMs = value['remainingTimeoutMs'];
    final projection = _scriptProjection;
    if (projection == null ||
        identity == null ||
        index is! int ||
        index < 0 ||
        selection is! int ||
        method is! String ||
        (value.containsKey('remainingTimeoutMs') &&
            (remainingTimeoutMs is! int ||
                remainingTimeoutMs < 0 ||
                remainingTimeoutMs >
                    compatibilityScriptMaxTimeout.inMilliseconds)) ||
        params is! Map) {
      throw const WebHostException('unavailable');
    }
    final Map<String, Object?> parameters;
    try {
      parameters = _normalizePlatformMap(params);
    } on FormatException {
      throw const WebHostException('unavailable');
    }
    if (identity.revision != _revision ||
        identity.sessionId != sessionId ||
        identity.epoch != epoch ||
        identity.generation != _generation ||
        (sharedLease != null && !sharedLease.isCurrent())) {
      throw const WebHostException('stale');
    }
    if (sharedLease != null) {
      unawaited(
        sharedLease.ended.then((failure) {
          if (failure == null) return;
          final reason = switch (failure.code) {
            'timeout' => CompatibilityScriptRevocation.timeout,
            'cancelled' => CompatibilityScriptRevocation.cancelled,
            'closed' => CompatibilityScriptRevocation.closed,
            _ => CompatibilityScriptRevocation.stale,
          };
          _scriptLeases.revoke(identity, reason);
        }),
      );
    }
    final activeFrame = projection.frames
        .where(
          (frame) =>
              frame.messageId == identity.frameId &&
              frame.messageIndex == index &&
              frame.selection == selection,
        )
        .firstOrNull;
    if (activeFrame == null) throw const WebHostException('stale');
    final gate = _scriptFrames.putIfAbsent(
      identity.frameId,
      _ScriptFrameGate.new,
    );
    final document = (
      url: identity.documentUrl,
      leaseId: identity.documentLeaseId,
    );
    try {
      return await _scriptLeases.run(
        identity,
        remainingTimeout: remainingTimeoutMs is int
            ? Duration(milliseconds: remainingTimeoutMs)
            : null,
        isCurrent: () =>
            _current &&
            (sharedLease == null || sharedLease.isCurrent()) &&
            identity.generation == _generation &&
            identity.revision == _revision &&
            (_state.value == CompatibilitySurfaceState.ready ||
                _state.value == CompatibilitySurfaceState.loading) &&
            identical(_scriptFrames[identity.frameId], gate) &&
            gate.admits(document) &&
            projection.sameAs(_projection),
        dispatch: (lease) {
          gate.document ??= document;
          final callback = onLeasedScriptRequest;
          return callback == null
              ? onScriptRequest!(
                  activeFrame,
                  document.url,
                  method,
                  parameters,
                  lease.isCurrent,
                )
              : callback(activeFrame, document.url, method, parameters, lease);
        },
      );
    } on CompatibilityScriptLeaseRejection catch (error) {
      throw WebHostException(error.code);
    }
  }

  Future<Object?> _backgroundScriptRequest(
    Map<Object?, Object?> value, {
    WebHostMessageLease? sharedLease,
  }) async {
    final identity = readCompatibilityScriptIdentity(value);
    final id = value['backgroundScriptId'];
    final mount = value['backgroundMount'];
    final method = value['method'];
    final params = value['params'];
    final timeout = value['remainingTimeoutMs'];
    final callback = onBackgroundScriptRequest;
    if (!_ready ||
        !_backgroundScriptsActiveWanted ||
        !isBackgroundScriptsVisible() ||
        callback == null ||
        identity == null ||
        id is! String ||
        mount is! int ||
        mount < 1 ||
        method is! String ||
        !enabledScriptMethods.contains(method) ||
        params is! Map ||
        timeout is! int ||
        timeout <= 0 ||
        timeout > 30000 ||
        identity.sessionId != sessionId ||
        identity.epoch != epoch ||
        identity.generation != _generation ||
        identity.revision != 1 ||
        !_backgroundDocumentUrl.hasMatch(identity.documentUrl) ||
        identity.frameId !=
            'background-${Uri.parse(identity.documentUrl).pathSegments.last}' ||
        mount <= (_retiredBackgroundMounts[id] ?? 0) ||
        (sharedLease != null && !sharedLease.isCurrent())) {
      throw const WebHostException('stale');
    }
    final script = backgroundScriptSet?.scripts
        .where((script) => script.id == id)
        .firstOrNull;
    if (script == null) throw const WebHostException('unavailable');
    final document = (
      url: identity.documentUrl,
      leaseId: identity.documentLeaseId,
    );
    final bound = _backgroundFrames.putIfAbsent(
      identity.frameId,
      () => (scriptId: id, mount: mount, gate: _ScriptFrameGate()),
    );
    final gate = bound.gate;
    if (bound.scriptId != id ||
        bound.mount != mount ||
        !gate.admits(document)) {
      throw const WebHostException('stale');
    }
    if (sharedLease != null) {
      unawaited(
        sharedLease.ended.then((failure) {
          if (failure != null) {
            _scriptLeases.revoke(identity, CompatibilityScriptRevocation.stale);
          }
        }),
      );
    }
    try {
      return await _scriptLeases.run(
        identity,
        remainingTimeout: Duration(milliseconds: timeout),
        isCurrent: () =>
            _ready &&
            _backgroundScriptsActiveWanted &&
            isBackgroundScriptsVisible() &&
            (sharedLease == null || sharedLease.isCurrent()) &&
            identical(_backgroundFrames[identity.frameId]?.gate, gate) &&
            gate.admits(document),
        dispatch: (lease) {
          gate.document ??= document;
          return callback(script, method, _normalizePlatformMap(params), lease);
        },
      );
    } on CompatibilityScriptLeaseRejection catch (error) {
      throw WebHostException(error.code);
    }
  }

  static Map<String, Object?> _normalizePlatformMap(Map<Object?, Object?> raw) {
    final result = <String, Object?>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw const FormatException('Non-string platform map key');
      }
      result[key] = _normalizePlatformValue(entry.value);
    }
    return Map<String, Object?>.unmodifiable(result);
  }

  static Object? _normalizePlatformValue(Object? value) {
    if (value is Map) {
      return _normalizePlatformMap(value);
    }
    if (value is List) {
      return List<Object?>.unmodifiable([
        for (final item in value) _normalizePlatformValue(item),
      ]);
    }
    return value;
  }

  /// 将可信宿主的事件投递到真实脚本请求绑定的唯一 frame。身份来自宿主，
  /// 绝不读取脚本参数；帧重建、世代变化或授权撤销后投递立即失败。
  Future<bool> dispatchScriptEvent({
    required String sessionId,
    required int epoch,
    required int generation,
    required String frameId,
    required String documentUrl,
    required int revision,
    required String documentLeaseId,
    required String eventId,
    required String event,
    required String listenerId,
    required List<Object?> args,
  }) async {
    final projection = _scriptProjection;
    final background = _backgroundFrames[frameId];
    final gate = background?.gate ?? _scriptFrames[frameId];
    final document = (url: documentUrl, leaseId: documentLeaseId);
    if (!_ready ||
        sessionId != this.sessionId ||
        epoch != this.epoch ||
        generation != _generation ||
        (background == null
            ? revision != _revision ||
                  projection == null ||
                  !projection.frames.any((frame) => frame.messageId == frameId)
            : revision != 1 ||
                  !_backgroundScriptsActiveWanted ||
                  !isBackgroundScriptsVisible()) ||
        gate == null ||
        !gate.admits(document) ||
        eventId.isEmpty ||
        eventId.length > 128 ||
        event.isEmpty ||
        event.length > 128 ||
        listenerId.isEmpty ||
        listenerId.length > 128 ||
        documentUrl.isEmpty ||
        documentUrl.length > 512 ||
        !isCompatibilityLeaseId(documentLeaseId) ||
        args.length > 64) {
      return false;
    }
    try {
      if (utf8.encode(jsonEncode(args)).length > 65536) return false;
    } catch (_) {
      return false;
    }
    final host = _host;
    if (host == null) return false;
    try {
      final instance = _hostInstance;
      final bool accepted;
      if (host case final WebHostMessagePort messagePort
          when instance != null) {
        accepted = await messagePort.dispatchMessage(
          WebHostMessage(
            document: WebHostDocumentIdentity(
              instance: instance,
              revision: revision,
              frameId: frameId,
              documentUrl: documentUrl,
              documentLeaseId: documentLeaseId,
              origin: Uri.parse(documentUrl).origin,
              isMainFrame: false,
            ),
            eventId: eventId,
            name: event,
            capability: event,
            payload: {'listenerId': listenerId, 'args': args},
          ),
        );
      } else {
        accepted = await host.dispatchScriptEvent(_scope, (
          revision: revision,
          frameId: frameId,
          documentUrl: documentUrl,
          documentLeaseId: documentLeaseId,
          eventId: eventId,
          event: event,
          listenerId: listenerId,
          args: args,
        ));
      }
      final current = _scriptProjection;
      return accepted &&
          _ready &&
          identical(
            _backgroundFrames[frameId]?.gate ?? _scriptFrames[frameId],
            gate,
          ) &&
          gate.admits(document) &&
          (background != null
              ? _backgroundScriptsActiveWanted
              : current != null &&
                    projection != null &&
                    projection.sameAs(current));
    } on WebHostException {
      return false;
    }
  }

  void _proposeAction(Map<dynamic, dynamic> value) {
    final callback = onAction;
    final sent = _sent;
    if (callback == null ||
        sent == null ||
        !_ready ||
        value['revision'] != _sentRevision ||
        _sentRevision != _revision) {
      return;
    }
    final kind = switch (value['kind']) {
      'reply' => CompatibilityActionKind.reply,
      'continue' => CompatibilityActionKind.continueReply,
      _ => null,
    };
    final text = value['text'];
    if (kind == null ||
        (kind == CompatibilityActionKind.reply
            ? text is! String ||
                  text.trim().isEmpty ||
                  text.length > compatibilityReplyTextLimit ||
                  text.contains('\u0000')
            : text != null)) {
      return;
    }
    for (final frame in sent.frames) {
      if (frame.messageId == value['id']) {
        callback(
          CompatibilityAction(frame: frame, kind: kind, text: text as String?),
        );
        return;
      }
    }
  }

  bool _isCurrentFrameUrl(String id, String value) {
    if (value.length > 512) return false;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.isScheme('https') ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        !_frameOrigin.hasMatch(uri.host)) {
      return false;
    }
    final parts = uri.pathSegments;
    return parts.length == 3 &&
        parts[0] == 'frame' &&
        parts[1] == id &&
        (int.tryParse(parts[2]) ?? 0) > 0;
  }

  static final _frameOrigin = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.invalid$',
  );

  bool _knownFrame(String id) =>
      isCompatibilityIdentifier(id) &&
      _projection.frames.any((frame) => frame.messageId == id);

  Future<bool> destroyFrame(String id) =>
      _changeScriptFrame(id, rebuild: false);

  Future<bool> rebuildFrame(String id) => _changeScriptFrame(id, rebuild: true);

  Future<bool> _changeScriptFrame(String id, {required bool rebuild}) async {
    if (!_ready || !_knownFrame(id)) return false;
    Future<bool> change() async =>
        await _command<bool>(
          (host, scope) => host.changeFrame(scope, id, rebuild: rebuild),
        ) ??
        false;
    if (!_scriptsEnabled) return change();
    if (!(_scriptProjection?.frames.any((frame) => frame.messageId == id) ??
        false)) {
      return false;
    }
    final gate = _scriptFrames.putIfAbsent(id, _ScriptFrameGate.new);
    if (gate.changing) return false;
    gate.changing = true;
    gate.blocked = true;
    gate.retired = gate.document ?? gate.retired;
    gate.document = null;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale, frameId: id);
    try {
      final accepted = await change();
      if (!identical(_scriptFrames[id], gate) || !_ready) return false;
      if (accepted && rebuild) gate.blocked = false;
      return accepted;
    } finally {
      gate.changing = false;
    }
  }

  Future<bool> setViewportHeight(double height) async {
    if (!height.isFinite || height < 1 || height > 8192) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return await _command((host, scope) {
          final instance = _hostInstance;
          if (host case final WebHostViewportPort viewportPort
              when instance != null) {
            return viewportPort.updateViewport(
              instance,
              WebHostViewport(width: 0, height: height),
            );
          }
          return host.setViewportHeight(scope, height);
        }, serializeWithSync: true) ??
        false;
  }

  Future<CompatibilityFrameMeasurement?> measureFrame(String id) async {
    if (!_knownFrame(id)) return null;
    final result = await _command(
      (host, scope) => host.measureFrame(scope, id),
    );
    if (result == null) return null;
    final height = result.height;
    final viewport = result.viewportHeight;
    if (!height.isFinite ||
        !viewport.isFinite ||
        height < 1 ||
        height > 32768 ||
        viewport < 1 ||
        viewport > 8192) {
      return null;
    }
    return CompatibilityFrameMeasurement(
      height: height.toDouble(),
      viewportHeight: viewport.toDouble(),
    );
  }

  /// 静态原型遗留探针已禁用；不会以假数据冒充真实会话。
  Future<CompatibilityFakeMirror?> readFakeMirror(String id) async => null;

  Future<T?> _command<T>(
    Future<T?> Function(WebHostPort host, WebHostScope scope) send, {
    bool serializeWithSync = false,
  }) async {
    if (!_ready) return null;
    final generation = _generation;
    final revision = _revision;
    final host = _host!;
    bool live() =>
        _ready &&
        generation == _generation &&
        revision == _revision &&
        identical(host, _host);
    Future<T?> deliver() async {
      if (!live()) return null;
      final result = await send(
        host,
        _scope,
      ).timeout(const Duration(seconds: 10));
      return live() ? result : null;
    }

    try {
      // ready 的同步监听器会先提交视口；将它也登记在更新门中，后来的投影不能越过它。
      if (serializeWithSync) return await _serializeHostSync(deliver);
      // 测量和重建只等当前投影稳定，不占住更新门等待旧文档回执。
      final projectionSync = _syncing;
      final scriptSync = _scriptSync;
      if (projectionSync != null) await projectionSync;
      if (scriptSync != null) await scriptSync;
      return await deliver();
    } on WebHostException catch (error) {
      if (_current && generation == _generation) _fail(_issue(error.code));
    } on TimeoutException {
      if (_current && generation == _generation) {
        _fail(CompatibilityIssue.unavailable);
      }
    }
    return null;
  }

  static CompatibilityIssue _issue(String code) => switch (code) {
    'busy' => CompatibilityIssue.busy,
    'unavailable' => CompatibilityIssue.unavailable,
    'input_too_large' => CompatibilityIssue.inputTooLarge,
    'invalid_input' => CompatibilityIssue.invalidInput,
    'renderer_gone' => CompatibilityIssue.rendererGone,
    _ => CompatibilityIssue.failed,
  };

  void detach() {
    final host = _host;
    final scope = _scope;
    final instance = _hostInstance;
    _host = null;
    _hostInstance = null;
    _generation++;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
    _scriptProjection = null;
    _scriptFrames.clear();
    _revokeBackgroundFrames();
    _backgroundScriptsActiveWanted = false;
    _retiredBackgroundMounts.clear();
    _clearBackgroundStatuses();
    _backgroundStatusRevision.value++;
    _starting = false;
    _syncing = null;
    _scriptSync = null;
    _hostSyncTail = Future<void>.value();
    _sentScriptState = null;
    _sent = null;
    _sentRevision = 0;
    documents = const [];
    if (identical(_leases[sessionId], this)) _leases.remove(sessionId);
    if (host != null) {
      host.setEventHandler(null);
      if (host case final WebHostMessagePort messagePort
          when instance != null) {
        messagePort.setMessageHandler(instance, null);
      }
      if (host case final WebHostLifecyclePort lifecyclePort
          when instance != null) {
        lifecyclePort.setLifecycleHandler(instance, null);
        _teardown = lifecyclePort
            .disposeInstance(instance)
            .catchError((Object _) {});
      } else {
        _teardown = host.stop(scope).catchError((Object _) {});
      }
    }
    if (!_disposed) _state.value = CompatibilitySurfaceState.detached;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.closed);
    detach();
    _state.value = CompatibilitySurfaceState.disposed;
    _state.dispose();
    _diagnosticRevision.dispose();
    _backgroundStatusRevision.dispose();
  }
}
