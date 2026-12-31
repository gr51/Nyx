// 管理单会话卡片面的租约、动态投影、点击提案和释放。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../web_host_port.dart';
import 'android_sandbox_view.dart' show AndroidSandboxWebHost;
import 'background_scripts.dart';
import 'sandbox_action.dart';
import 'sandbox_assets.dart';
import 'sandbox_background_controller.dart';
import 'sandbox_failure.dart';
import 'sandbox_method_catalog.dart';
import 'sandbox_projection.dart';
import 'sandbox_script_lease.dart';
import 'sandbox_surface_models.dart';

export 'android_sandbox_view.dart' show sandboxSurfaceViewType;
export 'background_scripts.dart'
    show SandboxBackgroundScript, SandboxBackgroundScriptSet;
export 'sandbox_script_lease.dart'
    show SandboxScriptIdentity, SandboxScriptLease, SandboxScriptRevocation;
export 'sandbox_surface_models.dart'
    show
        SandboxBackgroundScriptRequest,
        SandboxBackgroundScriptStatus,
        SandboxDocumentStatus,
        SandboxFakeMirror,
        SandboxFrameMeasurement,
        SandboxLeasedScriptRequest,
        SandboxScriptEventDocumentIdentity,
        SandboxScriptRequest,
        SandboxStaticClickHandler,
        SandboxSurfaceState;

bool _alwaysVisible() => true;

class SandboxSurface {
  SandboxSurface({
    required this.sessionId,
    required this.epoch,
    required SandboxProjection projection,
    required this.assets,
    required this.isCurrent,
    this.ownerKey,
    this.onAction,
    this.resolveStaticClickHandler,
    this.buildBridgeScript,
    this.initialDataJson = '{}',
    this.readScriptState,
    this.onScriptRequest,
    this.onLeasedScriptRequest,
    this.onBackgroundScriptRequest,
    this.onSystemUiChanged,
    this.onReloadRequested,
    this.onOverscroll,
    this.externalResourcesEnabled = true,
    List<String> backgroundScripts = const [],
    this.backgroundScriptSet,
    this.backgroundScriptsInitiallyActive = true,
    this.isBackgroundScriptsVisible = _alwaysVisible,
    Set<String> enabledScriptMethods = const {},
    // ignore: prefer_initializing_formals
  }) : _projection = projection,
       backgroundScripts = List.unmodifiable(backgroundScripts),
       enabledScriptMethods = Set.unmodifiable({
         if (onLeasedScriptRequest != null || onScriptRequest != null)
           for (final method in enabledScriptMethods)
             if (SandboxMethodCatalog.androidTransportMethods.contains(method))
               method,
       }) {
    if (!isCompatibilityIdentifier(sessionId) ||
        epoch < 0 ||
        epoch > 9007199254740991 ||
        (backgroundScriptSet != null &&
            (!_scriptsEnabled || this.backgroundScripts.isNotEmpty))) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
  }

  final String sessionId;
  final int epoch;
  final SandboxAssets assets;
  final bool Function() isCurrent;

  /// 独立插件文档可各持一个所有者；未提供时保留同会话仅一卡面的旧互斥行为。
  final Object? ownerKey;
  Object get _leaseOwner => ownerKey ?? sessionId;
  final ValueChanged<SandboxAction>? onAction;

  /// 插件可把静态文档的点击属性解释成待确认的回复文本。
  final SandboxStaticClickHandler? resolveStaticClickHandler;
  final String Function()? buildBridgeScript;

  /// 一次性初始化 JSON；通过独立数据资源在作者脚本之前安装。
  final String initialDataJson;
  final Map<String, Object?> Function()? readScriptState;
  final SandboxScriptRequest? onScriptRequest;
  final SandboxLeasedScriptRequest? onLeasedScriptRequest;
  final SandboxBackgroundScriptRequest? onBackgroundScriptRequest;

  /// 系统选择器或确认窗口暂时接管焦点，调用方保留原文档等待结果。
  final ValueChanged<bool>? onSystemUiChanged;
  final VoidCallback? onReloadRequested;

  /// 卡内滚动容器到达顶部或底部继续拖动时，把越界增量交还给外层滚动列表。
  final ValueChanged<double>? onOverscroll;
  final bool externalResourcesEnabled;
  final List<String> backgroundScripts;

  /// 显式请求独立后台文档，不会降级成在每个消息文档中注入源码。
  final SandboxBackgroundScriptSet? backgroundScriptSet;
  final bool backgroundScriptsInitiallyActive;
  final bool Function() isBackgroundScriptsVisible;

  static final optionalScriptMethods =
      SandboxMethodCatalog.optionalScriptMethods;

  /// 由可信调用方显式声明，并与传输词表求交；每次请求仍须通过业务授权与租约校验。
  final Set<String> enabledScriptMethods;

  bool get _scriptsEnabled =>
      buildBridgeScript != null &&
      (onScriptRequest != null || onLeasedScriptRequest != null);
  String _bridgeSource() {
    final value = buildBridgeScript!();
    if (value.isEmpty) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
    return value;
  }

  SandboxProjection _projection;
  SandboxProjection? _sent;
  SandboxProjection? _scriptProjection;
  static final _scriptWorkBudget = SandboxScriptWorkBudget();
  final _scriptLeases = SandboxScriptLeaseRegistry(
    workBudget: _scriptWorkBudget,
  );
  final _scriptFrames = <String, SandboxScriptFrameGate>{};
  final _frameReloadMounts = <String, int>{};
  late final SandboxBackgroundController _background =
      SandboxBackgroundController(
        sessionId: sessionId,
        epoch: epoch,
        scriptSet: backgroundScriptSet,
        enabledScriptMethods: enabledScriptMethods,
        isVisible: isBackgroundScriptsVisible,
        scriptLeases: _scriptLeases,
        onRequest: onBackgroundScriptRequest,
      );
  static final _leases = <Object, SandboxSurface>{};
  final _state = ValueNotifier(SandboxSurfaceState.detached);
  final _diagnosticRevision = ValueNotifier(0);
  ValueListenable<SandboxSurfaceState> get state => _state;
  ValueListenable<int> get diagnosticRevision => _diagnosticRevision;
  ValueListenable<int> get backgroundStatusRevision =>
      _background.statusRevision;
  Map<String, SandboxBackgroundScriptStatus> get backgroundScriptStatuses =>
      _background.statuses;
  List<SandboxDocumentStatus> documents = const [];
  double floatingDockHeight = 0;
  SandboxIssue? failure;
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
  bool get _ready => _current && _state.value == SandboxSurfaceState.ready;
  bool get _canAttach =>
      !_disposed && _host == null && !_starting && isCurrent();
  WebHostScope get _scope =>
      (sessionId: sessionId, epoch: epoch, generation: _generation);

  /// 兼容已有调用；聊天生产入口直接提供已创建视图的宿主端口。
  Future<bool> attach(int viewId) async {
    if (!_canAttach) return false;
    if (viewId < 0) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
    return _attachHost(AndroidSandboxWebHost(viewId));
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
    if (_leases.containsKey(_leaseOwner)) {
      failure = SandboxIssue.busy;
      _state.value = SandboxSurfaceState.failed;
      return false;
    }
    _leases[_leaseOwner] = this;
    _background.activeWanted =
        backgroundScriptSet != null &&
        backgroundScriptsInitiallyActive &&
        isBackgroundScriptsVisible();
    _host = host;
    host.setEventHandler((event) => _receive(host, event));
    return _start();
  }

  void _bindSharedHost(WebHostPort host, WebHostScope scope) {
    // 真实 viewId 由平台适配器提供，不能用会话 ID 冒充实例 ID。
    if (host is! AndroidSandboxWebHost) return;
    final instance = host.sharedInstance(scope);
    _hostInstance = instance;
    host.setLifecycleHandler(instance, (event) {
      if (!identical(host, _host) || event.instance != _hostInstance) return;
      if (event.state == WebHostLifecycleState.failed ||
          event.state == WebHostLifecycleState.suspended ||
          event.state == WebHostLifecycleState.stopping ||
          event.state == WebHostLifecycleState.stopped ||
          event.state == WebHostLifecycleState.disposed) {
        _scriptLeases.revokeAll(SandboxScriptRevocation.unavailable);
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
  Future<bool> replaceProjection(SandboxProjection projection) {
    if (_disposed ||
        !isCurrent() ||
        projection.forwardStaticClickHandlers !=
            _projection.forwardStaticClickHandlers) {
      return Future.value(false);
    }
    _projection = projection;
    final scriptProjection = _scriptProjection;
    if (scriptProjection != null) {
      try {
        if (!scriptProjection.sameAs(projection)) {
          for (final id in _scriptFrames.keys) {
            _scriptLeases.revokeAll(SandboxScriptRevocation.stale, frameId: id);
          }
        }
      } on SandboxException catch (error) {
        _fail(error.issue);
        return Future.value(false);
      }
    }
    if (!_ready) {
      return Future.value(_state.value != SandboxSurfaceState.failed);
    }
    return _sync();
  }

  /// 记录会话的启停意图；不可见时接受延期不等于已挂载。
  Future<bool> setBackgroundScriptsActive(bool active) async {
    if (!_scriptsEnabled || backgroundScriptSet == null || !_current) {
      return false;
    }
    _background.activeWanted = active;
    if (!active) _background.revokeFrames();
    if (!_ready) return _state.value != SandboxSurfaceState.failed;

    // 不等启用回执才发送停用。原生按通道顺序收取意图并串行更新帧。
    final request = _background.nextActivationSerial();
    final generation = _generation;
    final host = _host!;
    bool live() =>
        _ready && generation == _generation && identical(host, _host);
    var issue = SandboxIssue.unavailable;
    try {
      Future<WebHostBackgroundActivation>? response;
      await _serializeHostSync(() async {
        if (!live() || !_background.isCurrentActivationSerial(request)) return;
        // 发送排在投影/状态同步之后；若仍在更新中则由原生按最新意图继续收敛。
        response = host
            .setBackgroundScriptsActive(_scope, active)
            .timeout(const Duration(seconds: 10));
      });
      final pending = response;
      if (pending == null) return live();
      final result = await pending;
      if (result != WebHostBackgroundActivation.rejected) return live();
    } on WebHostException catch (error) {
      issue = sandboxIssueForHostCode(error.code);
    } on TimeoutException {
      // 超时仅能影响当前请求，不能让迟到的回执停掉已恢复的会话。
    }
    if (!live()) return false;
    if (!_background.isCurrentActivationSerial(request)) return true;
    _fail(issue);
    return false;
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
          _fail(SandboxIssue.failed);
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
                _fail(SandboxIssue.failed);
              }
              return false;
            }
            _sent = projection;
            _sentRevision = revision;
          }
          return true;
        });
      } on SandboxException catch (error) {
        accepted = false;
        if (_current && generation == _generation) _fail(error.issue);
      } on WebHostException catch (error) {
        accepted = false;
        if (_current && generation == _generation) _fail(sandboxIssueForHostCode(error.code));
      } on TimeoutException {
        accepted = false;
        if (_current && generation == _generation) {
          _fail(SandboxIssue.unavailable);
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
      _background.resetForStart();
      _scriptLeases.beginGeneration(generation);
      final projection = _projection;
      _revision = 1;
      _sent = projection;
      _sentRevision = _revision;
      _useScriptProjection(projection);
      failure = null;
      documents = const [];
      if (!live()) return false;
      _state.value = SandboxSurfaceState.loading;
      if (!live()) return false;
      final scriptSet = backgroundScriptSet;
      if (scriptSet != null) {
        final supported = await host.supportsBackgroundScripts().timeout(
          const Duration(seconds: 15),
        );
        if (!live()) return false;
        if (!supported) {
          throw const SandboxException(SandboxIssue.unavailable);
        }
      }
      final bridgeScript = _scriptsEnabled ? _bridgeSource() : null;
      if (!live()) return false;
      // 初始化数据按块回执控制进度；启动超时由平台适配器在传输完成后单独计算。
      final accepted = await host.start(
        scope,
        projection: projection,
        assets: assets,
        externalResourcesEnabled: externalResourcesEnabled,
        bridgeScript: bridgeScript,
        initialDataJson: _scriptsEnabled ? initialDataJson : '{}',
        enabledScriptMethods: bridgeScript == null
            ? null
            : enabledScriptMethods,
        backgroundScriptSet: scriptSet,
        backgroundScripts: backgroundScripts,
      );
      if (!live()) {
        if (accepted) unawaited(host.stop(scope).catchError((Object _) {}));
        return false;
      }
      if (!accepted) _fail(SandboxIssue.failed);
      return accepted && live() && _state.value != SandboxSurfaceState.failed;
    } on SandboxException catch (error) {
      if (_current && generation == _generation) _fail(error.issue);
      return false;
    } on WebHostException catch (error) {
      if (_current && generation == _generation) _fail(sandboxIssueForHostCode(error.code));
      return false;
    } on TimeoutException {
      if (_current && generation == _generation) {
        _fail(SandboxIssue.unavailable);
      }
      return false;
    } on StateError {
      if (_current && generation == _generation) {
        _fail(SandboxIssue.unavailable);
      }
      return false;
    } finally {
      if (generation == _generation) {
        _starting = false;
        if (_ready) unawaited(_sync());
      }
    }
  }

  void _fail(SandboxIssue issue) {
    final host = _host;
    final scope = _scope;
    if (kDebugMode) {
      debugPrint(
        '[NyxSandboxSurface] fail issue=$issue state=${_state.value} '
        'gen=$_generation rev=$_revision sentRev=$_sentRevision '
        'scope=${scope.sessionId}/${scope.epoch}/${scope.generation}',
      );
    }
    _scriptLeases.revokeAll(SandboxScriptRevocation.unavailable);
    failure = issue;
    _state.value = SandboxSurfaceState.failed;
    if (host != null) unawaited(host.stop(scope).catchError((Object _) {}));
  }

  void _useScriptProjection(SandboxProjection projection) {
    for (final id in _scriptFrames.keys) {
      _scriptLeases.revokeAll(SandboxScriptRevocation.stale, frameId: id);
    }
    _scriptProjection = _scriptsEnabled ? projection : null;
    _scriptFrames.clear();
  }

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
      _scriptLeases.revokeAll(SandboxScriptRevocation.stale);
      if (kind == WebHostEventKind.scriptRequest) {
        throw const WebHostException('stale');
      }
      return null;
    }
    if (kind == WebHostEventKind.state) {
      if (value['state'] == 'overscroll') {
        final raw = value['deltaY'];
        if (raw is num && raw.isFinite && raw.abs() >= 0.5 && raw.abs() <= 4096) {
          onOverscroll?.call(raw.toDouble());
        }
      } else if (value['state'] == 'reload_requested' && _ready) {
        onReloadRequested?.call();
      } else if (value['state'] == 'ready' &&
          _state.value == SandboxSurfaceState.loading) {
        _state.value = SandboxSurfaceState.ready;
        if (!_ready || event.scope != _scope || !identical(host, _host)) {
          return null;
        }
        // 后台核心脚本需先于消息帧激活，避免消息帧挂载时因后台全局变量尚未就绪而超时。
        if (backgroundScriptSet != null) {
          unawaited(setBackgroundScriptsActive(_background.activeWanted));
        }
        unawaited(_sync());
        unawaited(syncScriptState());
      } else if (value['state'] == 'failed') {
        _fail(
          sandboxIssueForHostCode(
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
        final next = <SandboxDocumentStatus>[];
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
              isValidSandboxFrameUrl(id, reloadUrl) &&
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
            SandboxDocumentStatus(
              messageId: id,
              height: height,
              interactiveScroll: frame['interactiveScroll'] == true,
              issues: List.unmodifiable([
                for (final issue in frame['issues'] as List)
                  if (issue == 'missing_resource')
                    SandboxDocumentIssue.missingResource
                  else if (issue == 'unsupported_document')
                    SandboxDocumentIssue.unsupportedDocument
                  else if (issue == 'layout_overflow')
                    SandboxDocumentIssue.layoutOverflow
                  else if (issue == 'load_failed')
                    SandboxDocumentIssue.loadFailed
                  else if (issue == 'script_failed')
                    SandboxDocumentIssue.scriptFailed,
              ]),
            ),
          );
        }
        documents = List.unmodifiable(next);
        final rawDock = value['dockHeight'];
        floatingDockHeight =
            rawDock is num &&
                rawDock.isFinite &&
                rawDock >= 0 &&
                rawDock <= 4096
            ? rawDock.toDouble()
            : 0;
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

  void _receiveBackgroundScriptState(Map<Object?, Object?> value) =>
      _background.receiveState(
        value,
        ready: _ready,
        scriptsEnabled: _scriptsEnabled,
        generation: _generation,
      );

  void _scriptRequestRevoked(Map<Object?, Object?> value) {
    final identity = readCompatibilityScriptIdentity(value);
    if (identity == null) return;
    final reason = switch (value['reason']) {
      'cancelled' => SandboxScriptRevocation.cancelled,
      'timeout' => SandboxScriptRevocation.timeout,
      'stale' => SandboxScriptRevocation.stale,
      'unavailable' => SandboxScriptRevocation.unavailable,
      'closed' => SandboxScriptRevocation.closed,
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
        !enabledScriptMethods.contains(method) ||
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
      parameters = normalizeSandboxPlatformMap(params);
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
            'timeout' => SandboxScriptRevocation.timeout,
            'cancelled' => SandboxScriptRevocation.cancelled,
            'closed' => SandboxScriptRevocation.closed,
            _ => SandboxScriptRevocation.stale,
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
      SandboxScriptFrameGate.new,
    );
    final document = (
      url: identity.documentUrl,
      leaseId: identity.documentLeaseId,
    );
    try {
      bool leaseCurrent() {
        final ready =
            _state.value == SandboxSurfaceState.ready ||
            _state.value == SandboxSurfaceState.loading;
        final gateSame = identical(_scriptFrames[identity.frameId], gate);
        final admits = gate.admits(document);
        final same = projection.sameAs(_projection);
        final ok =
            _current &&
            (sharedLease == null || sharedLease.isCurrent()) &&
            identity.generation == _generation &&
            identity.revision == _revision &&
            ready &&
            gateSame &&
            admits &&
            same;
        if (kDebugMode && !ok) {
          debugPrint(
            '[SandboxSurface] script lease stale current=$_current '
            'gen=${identity.generation == _generation} '
            'rev=${identity.revision == _revision} ready=$ready '
            'gate=$gateSame admits=$admits same=$same '
            'frame=${identity.frameId} state=${_state.value}',
          );
        }
        return ok;
      }

      return await _scriptLeases.run(
        identity,
        remainingTimeout: remainingTimeoutMs is int
            ? Duration(milliseconds: remainingTimeoutMs)
            : null,
        isCurrent: leaseCurrent,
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
    } on SandboxScriptLeaseRejection catch (error) {
      throw WebHostException(error.code);
    }
  }

  Future<Object?> _backgroundScriptRequest(
    Map<Object?, Object?> value, {
    WebHostMessageLease? sharedLease,
  }) => _background.handleRequest(
    value,
    isReady: () => _ready,
    readState: () => _state.value,
    generation: _generation,
    sharedLease: sharedLease,
  );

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
    final background = _background.frameOf(frameId);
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
                  !_background.activeWanted ||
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
        !isCompatibilityLeaseId(documentLeaseId)) {
      return false;
    }
    try {
      jsonEncode(args);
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
            _background.frameOf(frameId)?.gate ?? _scriptFrames[frameId],
            gate,
          ) &&
          gate.admits(document) &&
          (background != null
              ? _background.activeWanted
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
    if (value['kind'] == 'clickHandler') {
      final resolver = resolveStaticClickHandler;
      if (_scriptsEnabled ||
          !sent.forwardStaticClickHandlers ||
          resolver == null) {
        return;
      }
      final source = compatibilityStaticClickSource(value['text']);
      if (source == null) return;
      final frame = sent.frames
          .where((frame) => frame.messageId == value['id'])
          .firstOrNull;
      if (frame == null) return;
      final generation = _generation;
      final revision = _sentRevision;
      bool current() =>
          _ready &&
          _generation == generation &&
          _revision == revision &&
          _sentRevision == revision &&
          sent.sameAs(_projection);
      if (!current()) return;
      unawaited(_resolveStaticAction(value, frame, source, resolver, current));
      return;
    }
    final action = SandboxAction.tryFromPlatform(value, frames: sent.frames);
    if (action != null) callback(action);
  }

  Future<void> _resolveStaticAction(
    Map<dynamic, dynamic> value,
    SandboxFrame frame,
    String source,
    SandboxStaticClickHandler resolver,
    bool Function() current,
  ) async {
    final String? reply;
    try {
      reply = await resolver(frame, source, current);
    } on Object {
      return;
    }
    if (reply == null || !current()) return;
    final action = SandboxAction.tryFromPlatform(
      value,
      frames: [frame],
      resolveStaticClickHandler: (_) => reply,
    );
    if (action != null) onAction?.call(action);
  }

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
    final gate = _scriptFrames.putIfAbsent(id, SandboxScriptFrameGate.new);
    if (gate.changing) return false;
    gate.changing = true;
    gate.blocked = true;
    gate.retired = gate.document ?? gate.retired;
    gate.document = null;
    _scriptLeases.revokeAll(SandboxScriptRevocation.stale, frameId: id);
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
    if (!height.isFinite || height < 1) {
      throw const SandboxException(SandboxIssue.invalidInput);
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

  Future<SandboxFrameMeasurement?> measureFrame(String id) async {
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
        viewport < 1) {
      return null;
    }
    return SandboxFrameMeasurement(
      height: height.toDouble(),
      viewportHeight: viewport.toDouble(),
    );
  }

  /// 静态原型遗留探针已禁用；不会以假数据冒充真实会话。
  Future<SandboxFakeMirror?> readFakeMirror(String id) async => null;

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
      if (_current && generation == _generation) _fail(sandboxIssueForHostCode(error.code));
    } on TimeoutException {
      if (_current && generation == _generation) {
        _fail(SandboxIssue.unavailable);
      }
    }
    return null;
  }

  void detach() {
    final host = _host;
    final scope = _scope;
    final instance = _hostInstance;
    _host = null;
    _hostInstance = null;
    _generation++;
    _scriptLeases.revokeAll(SandboxScriptRevocation.stale);
    _scriptProjection = null;
    _scriptFrames.clear();
    _background.resetForDetach();
    _starting = false;
    _syncing = null;
    _scriptSync = null;
    _hostSyncTail = Future<void>.value();
    _sentScriptState = null;
    _sent = null;
    _sentRevision = 0;
    documents = const [];
    floatingDockHeight = 0;
    if (identical(_leases[_leaseOwner], this)) _leases.remove(_leaseOwner);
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
    if (!_disposed) _state.value = SandboxSurfaceState.detached;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _scriptLeases.revokeAll(SandboxScriptRevocation.closed);
    detach();
    _state.value = SandboxSurfaceState.disposed;
    _state.dispose();
    _diagnosticRevision.dispose();
    _background.dispose();
  }
}
