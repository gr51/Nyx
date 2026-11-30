// 管理单会话卡片面的租约、动态投影、点击提案和释放。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'background_scripts.dart';
import 'compatibility_action.dart';
import 'compatibility_assets.dart';
import 'compatibility_failure.dart';
import 'compatibility_projection.dart';
import 'compatibility_script_lease.dart';

export 'background_scripts.dart'
    show CompatibilityBackgroundScript, CompatibilityBackgroundScriptSet;
export 'compatibility_script_lease.dart'
    show
        CompatibilityScriptIdentity,
        CompatibilityScriptLease,
        CompatibilityScriptRevocation;

const compatibilitySurfaceViewType = 'app.nyx/compatibility_surface';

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
  });
  final String messageId;
  final List<CompatibilityDocumentIssue> issues;
  final double? height;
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
    'chat.messages.set': 'chat.messages.set',
    'chat.messages.create': 'chat.messages.create',
    'chat.messages.delete': 'chat.messages.delete',
    'chat.messages.rotate': 'chat.messages.rotate',
    'vars.replace': 'vars.replace',
    'resource.worldbook.get': 'resource.worldbook.get',
    'resource.worldbook.replace': 'resource.worldbook.replace',
    'resource.worldbook.entries': 'resource.worldbook.entries',
    'resource.worldbook.settings': 'resource.worldbook.settings',
    'resource.worldbook.character': 'resource.worldbook.character',
    'resource.worldbook.names': 'resource.worldbook.names',
    'resource.worldbook.characterNames': 'resource.worldbook.characterNames',
    'resource.worldbook.chatName': 'resource.worldbook.chatName',
    'resource.worldbook.globalNames': 'resource.worldbook.globalNames',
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
  MethodChannel? _channel;
  Future<bool>? _syncing;
  Future<bool>? _scriptSync;
  String? _sentScriptState;
  int _generation = 0;
  int _revision = 1;
  int _sentRevision = 0;
  bool _disposed = false;
  bool _starting = false;

  bool get _current => !_disposed && _channel != null && isCurrent();
  bool get _ready =>
      _current && _state.value == CompatibilitySurfaceState.ready;
  Map<String, Object> get _scope => {
    'sessionId': sessionId,
    'epoch': epoch,
    'generation': _generation,
  };

  Future<bool> attach(int viewId) async {
    if (_disposed || _channel != null || _starting || !isCurrent()) {
      return false;
    }
    if (viewId < 0) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (_leases.containsKey(sessionId)) {
      failure = CompatibilityIssue.busy;
      _state.value = CompatibilitySurfaceState.failed;
      return false;
    }
    _leases[sessionId] = this;
    _backgroundScriptsActiveWanted =
        backgroundScriptSet != null && backgroundScriptsInitiallyActive;
    _channel = MethodChannel('$compatibilitySurfaceViewType/$viewId');
    _channel!.setMethodCallHandler(_receive);
    return _start();
  }

  /// 加载中也记录最新投影；串行合并快速变化，不能让迟到的旧正文覆盖新回复。
  Future<bool> replaceProjection(CompatibilityProjection projection) {
    if (_disposed || !isCurrent()) return Future.value(false);
    _projection = projection;
    final scriptProjection = _scriptProjection;
    if (scriptProjection != null) {
      try {
        if (!scriptProjection.sameAs(projection)) {
          _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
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
    if (!_ready) return _state.value != CompatibilitySurfaceState.failed;

    // 不等启用回执才发送停用。原生按通道顺序收取意图并串行更新帧。
    final request = ++_backgroundRequestSerial;
    final generation = _generation;
    final channel = _channel!;
    bool live() =>
        _ready && generation == _generation && identical(channel, _channel);
    var issue = CompatibilityIssue.unavailable;
    try {
      final result = await channel
          .invokeMethod<String>('setBackgroundScriptsActive', {
            ..._scope,
            'active': active,
          })
          .timeout(const Duration(seconds: 10));
      if (result == 'applied' ||
          result == 'deferred' ||
          result == 'superseded') {
        return live();
      }
    } on MissingPluginException {
      // 当前平台没有后台脚本通道。
    } on PlatformException catch (error) {
      issue = _issue(error.code);
    } on TimeoutException {
      // 超时仅能影响当前请求，不能让迟到的回执停掉已恢复的会话。
    }
    if (!live()) return false;
    if (request != _backgroundRequestSerial) return true;
    _fail(issue);
    return false;
  }

  void _clearBackgroundStatuses() {
    _backgroundStatuses.clear();
    _backgroundDocuments.clear();
    _backgroundMounts.clear();
  }

  /// 与投影版本分开：正文不变时仍刷新变量/消息镜像，不重建 iframe 或重置输入。
  Future<bool> syncScriptState() {
    if (!_scriptsEnabled || readScriptState == null || !_ready) {
      return Future.value(false);
    }
    final pending = _scriptSync;
    if (pending != null) return pending;
    final generation = _generation;
    final channel = _channel!;
    final completion = Completer<bool>();
    _scriptSync = completion.future;
    unawaited(() async {
      var accepted = true;
      try {
        while (_ready && generation == _generation) {
          final state = readScriptState!();
          final encoded = jsonEncode(state);
          if (encoded == _sentScriptState) break;
          if (encoded.length > 1024 * 1024 ||
              utf8.encode(encoded).length > 1024 * 1024) {
            throw const CompatibilityException(
              CompatibilityIssue.inputTooLarge,
            );
          }
          final result = await channel
              .invokeMethod<Object?>('syncScriptState', {
                ..._scope,
                'state': state,
                'bridgeScript': _bridgeSource(),
              })
              .timeout(const Duration(seconds: 10));
          if (!_ready || generation != _generation || result != true) {
            accepted = false;
            break;
          }
          _sentScriptState = encoded;
        }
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
    final channel = _channel!;
    _syncing = completion.future;
    unawaited(() async {
      var accepted = true;
      try {
        while (_ready &&
            generation == _generation &&
            !(_sent?.sameAs(_projection) ?? false)) {
          final projection = _projection;
          final revision = ++_revision;
          _useScriptProjection(projection);
          final result = await channel
              .invokeMethod<Object?>('syncProjection', {
                ..._scope,
                'revision': revision,
                if (_scriptsEnabled) 'bridgeScript': _bridgeSource(),
                'frames': [
                  for (final frame in projection.frames) frame.toPlatform(),
                ],
              })
              .timeout(const Duration(seconds: 15));
          if (!_ready || _generation != generation || result != true) {
            accepted = false;
            if (_ready && _generation == generation) {
              _fail(CompatibilityIssue.failed);
            }
            break;
          }
          _sent = projection;
          _sentRevision = revision;
        }
      } on CompatibilityException catch (error) {
        accepted = false;
        if (_current && generation == _generation) _fail(error.issue);
      } on MissingPluginException {
        accepted = false;
        if (_current && generation == _generation) {
          _fail(CompatibilityIssue.unavailable);
        }
      } on PlatformException catch (error) {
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
    _retiredBackgroundMounts.clear();
    _clearBackgroundStatuses();
    _backgroundStatusRevision.value++;
    _scriptLeases.beginGeneration(generation);
    final projection = _projection;
    _revision = 1;
    _sent = projection;
    _sentRevision = _revision;
    _useScriptProjection(projection);
    failure = null;
    documents = const [];
    _state.value = CompatibilitySurfaceState.loading;
    try {
      final channel = _channel!;
      final scriptSet = backgroundScriptSet;
      if (scriptSet != null) {
        final capabilities = await channel
            .invokeMethod<Object?>('getCapabilities', const <String, Object?>{})
            .timeout(const Duration(seconds: 15));
        if (!_current || generation != _generation) return false;
        if (!CompatibilityBackgroundScriptSet.supports(capabilities)) {
          throw const CompatibilityException(CompatibilityIssue.unavailable);
        }
      }
      final accepted = await channel
          .invokeMethod<Object?>('start', {
            ..._scope,
            'frames': [
              for (final frame in projection.frames) frame.toPlatform(),
            ],
            ...assets.toStartArguments(scriptsEnabled: _scriptsEnabled),
            if (externalResourcesEnabled) 'externalResourcesEnabled': true,
            if (_scriptsEnabled) ...{
              'scriptsEnabled': true,
              'bridgeScript': _bridgeSource(),
              if (scriptSet != null)
                ...scriptSet.toStartArguments()
              else if (backgroundScripts.isNotEmpty)
                'backgroundScripts': backgroundScripts,
            },
          })
          .timeout(const Duration(seconds: 15));
      if (!_current || generation != _generation) return false;
      if (accepted != true) _fail(CompatibilityIssue.failed);
      final started =
          accepted == true && _state.value != CompatibilitySurfaceState.failed;
      if (started && scriptSet != null && _backgroundScriptsActiveWanted) {
        final activation = setBackgroundScriptsActive(true);
        final activated = await activation;
        if (!_current ||
            generation != _generation ||
            !identical(channel, _channel)) {
          return false;
        }
        if (!activated) {
          _fail(CompatibilityIssue.unavailable);
          return false;
        }
      }
      return _current &&
          generation == _generation &&
          started &&
          _state.value != CompatibilitySurfaceState.failed;
    } on CompatibilityException catch (error) {
      if (_current && generation == _generation) _fail(error.issue);
      return false;
    } on MissingPluginException {
      if (_current && generation == _generation) {
        _fail(CompatibilityIssue.unavailable);
      }
      return false;
    } on PlatformException catch (error) {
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
    final channel = _channel;
    final scope = _scope;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.unavailable);
    failure = issue;
    _state.value = CompatibilitySurfaceState.failed;
    if (channel != null) {
      unawaited(
        channel.invokeMethod<void>('stop', scope).catchError((Object _) {}),
      );
    }
  }

  void _useScriptProjection(CompatibilityProjection projection) {
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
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

  Future<Object?> _receive(MethodCall call) async {
    final value = call.arguments;
    if (value is! Map ||
        value['epoch'] is! int ||
        value['generation'] is! int ||
        !_scope.entries.every((entry) => value[entry.key] == entry.value)) {
      if (call.method == 'scriptRequest') {
        throw PlatformException(code: 'stale');
      }
      return null;
    }
    if (call.method == 'scriptRequestRevoked') {
      _scriptRequestRevoked(value);
      return null;
    }
    if (call.method == 'backgroundScriptState') {
      _receiveBackgroundScriptState(value);
      return null;
    }
    if (!_current) {
      _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
      if (call.method == 'scriptRequest') {
        throw PlatformException(code: 'stale');
      }
      return null;
    }
    if (call.method == 'state') {
      if (value['state'] == 'ready' &&
          _state.value == CompatibilitySurfaceState.loading) {
        _state.value = CompatibilitySurfaceState.ready;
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
    } else if (call.method == 'diagnostics') {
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
        for (final frame in decoded) {
          if (frame is! Map ||
              frame['id'] is! String ||
              frame['issues'] is! List) {
            return null;
          }
          final id = frame['id'] as String;
          if (!_knownFrame(id)) continue;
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
      } on FormatException {
        // 诊断不携带正文，损坏的非必要报告直接丢弃。
      }
    } else if (call.method == 'cardAction') {
      _proposeAction(value);
    } else if (call.method == 'scriptRequest') {
      return _scriptRequest(value);
    }
    return null;
  }

  static const _scriptMethods = {
    'state.flush',
    'chat.set',
    'vars.set',
    'worldbook.entries',
    'worldbook.get',
    'worldbook.replace',
    'worldbook.settings',
    'worldbook.character',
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

  Future<Object?> _scriptRequest(Map<Object?, Object?> value) async {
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
        (!_scriptMethods.contains(method) &&
            !enabledScriptMethods.contains(method)) ||
        (value.containsKey('remainingTimeoutMs') &&
            (remainingTimeoutMs is! int ||
                remainingTimeoutMs < 0 ||
                remainingTimeoutMs >
                    compatibilityScriptMaxTimeout.inMilliseconds)) ||
        params is! Map) {
      throw PlatformException(code: 'unavailable');
    }
    final Map<String, Object?> parameters;
    try {
      parameters = _normalizePlatformMap(params);
    } on FormatException {
      throw PlatformException(code: 'unavailable');
    }
    if (identity.revision != _revision) throw PlatformException(code: 'stale');
    final activeFrame = projection.frames
        .where(
          (frame) =>
              frame.messageId == identity.frameId &&
              frame.messageIndex == index &&
              frame.selection == selection,
        )
        .firstOrNull;
    if (activeFrame == null) throw PlatformException(code: 'stale');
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
      throw PlatformException(code: error.code);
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
    final gate = _scriptFrames[frameId];
    final document = (url: documentUrl, leaseId: documentLeaseId);
    if (!_ready ||
        sessionId != this.sessionId ||
        epoch != this.epoch ||
        generation != _generation ||
        revision != _revision ||
        projection == null ||
        !projection.frames.any((frame) => frame.messageId == frameId) ||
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
    final channel = _channel;
    if (channel == null) return false;
    try {
      final accepted = await channel.invokeMethod<bool>('scriptEvent', {
        ..._scope,
        'revision': revision,
        'frameId': frameId,
        'documentUrl': documentUrl,
        'documentLeaseId': documentLeaseId,
        'eventId': eventId,
        'event': event,
        'listenerId': listenerId,
        'args': args,
      });
      final current = _scriptProjection;
      return accepted == true &&
          _ready &&
          identical(_scriptFrames[frameId], gate) &&
          gate.admits(document) &&
          current != null &&
          projection.sameAs(current);
    } on PlatformException {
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

  bool _knownFrame(String id) =>
      isCompatibilityIdentifier(id) &&
      _projection.frames.any((frame) => frame.messageId == id);

  Future<bool> destroyFrame(String id) =>
      _changeScriptFrame(id, rebuild: false);

  Future<bool> rebuildFrame(String id) => _changeScriptFrame(id, rebuild: true);

  Future<bool> _changeScriptFrame(String id, {required bool rebuild}) async {
    if (!_ready || !_knownFrame(id)) return false;
    final method = rebuild ? 'rebuildFrame' : 'destroyFrame';
    if (!_scriptsEnabled) return await _command(method, {'id': id}) == true;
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
      final accepted = await _command(method, {'id': id}) == true;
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
    return await _command('setViewportHeight', {'height': height}) == true;
  }

  Future<CompatibilityFrameMeasurement?> measureFrame(String id) async {
    if (!_knownFrame(id)) return null;
    final result = await _command('measureFrame', {'id': id});
    if (result is! Map || result.length != 2) return null;
    final height = result['height'];
    final viewport = result['viewportHeight'];
    if (height is! num ||
        viewport is! num ||
        !height.isFinite ||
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

  Future<Object?> _command(String method, Map<String, Object> values) async {
    if (!_ready) return null;
    final generation = _generation;
    final revision = _revision;
    try {
      final result = await _channel!
          .invokeMethod<Object?>(method, {..._scope, ...values})
          .timeout(const Duration(seconds: 10));
      return _ready && generation == _generation && revision == _revision
          ? result
          : null;
    } on MissingPluginException {
      if (_current && generation == _generation) {
        _fail(CompatibilityIssue.unavailable);
      }
    } on PlatformException catch (error) {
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
    final channel = _channel;
    final scope = _scope;
    _channel = null;
    _generation++;
    _scriptLeases.revokeAll(CompatibilityScriptRevocation.stale);
    _scriptProjection = null;
    _scriptFrames.clear();
    _backgroundScriptsActiveWanted = false;
    _retiredBackgroundMounts.clear();
    _clearBackgroundStatuses();
    _backgroundStatusRevision.value++;
    _starting = false;
    _syncing = null;
    _scriptSync = null;
    _sentScriptState = null;
    _sent = null;
    _sentRevision = 0;
    documents = const [];
    if (identical(_leases[sessionId], this)) _leases.remove(sessionId);
    if (channel != null) {
      channel.setMethodCallHandler(null);
      unawaited(
        channel.invokeMethod<void>('stop', scope).catchError((Object _) {}),
      );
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
