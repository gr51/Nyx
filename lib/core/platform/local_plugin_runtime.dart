// 管理局部插件的会话租约、隔离存储和逐次授权的模型生成协议。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_web_host_adapter.dart';
import 'takeover_debug.dart';
import 'script_sandbox/android_sandbox_view.dart' show sandboxSurfaceViewType;
import 'generated/web_host.g.dart' as web_host;
import 'web_host_port.dart';
import 'plugin_generation_request.dart';
import 'quickjs_ng/quickjs_local_plugin_runtime.dart';

/// 插件与卡片共用同一宿主平台视图类型，创建参数 kind 选择插件实现。
const localPluginViewType = sandboxSurfaceViewType;
const localPluginCreationParams = <String, Object?>{'kind': 'plugin'};
const localPluginCreationParamsCodec = StandardMessageCodec();
// 本地文档与快照一次读写；上限只挡住异常超大负载，不参与分页。
const localPluginMaxContextUnits = 16 * 1024 * 1024;
const localPluginCapabilities = {
  'ui.render',
  'storage.local',
  'chat.read',
  localPluginGenerationCapability,
  'sdk.invoke',
};

/// 内部 SDK 接线标记不属于作者权限；业务读写仍由当前会话宿主处理。
class PluginSdkRequest {
  const PluginSdkRequest({
    required this.operation,
    required this.arguments,
    required this.isDocumentCurrent,
  });
  final String operation;
  final Map<String, Object?> arguments;
  final bool Function() isDocumentCurrent;
}

final localPluginAssetPath = RegExp(
  r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*$',
);
final _pluginDocumentLeasePattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// 需保留在 WebView 的能力集合（含脚本沙箱与卡片运行时；纯声明式 ui.render 槽位由源码 DOM 扫描判定）。
const _quickJsExcludedCapabilities = <String>{
  'script.sandbox',
  'card.runtime',
};

/// 尚未在 QuickJS-NG 无头垫片中提供的浏览器专属 DOM/Web API 用法。
final _webViewOnlyGlobalsPattern = RegExp(
  r'\b(?:DOMParser|CompressionStream|FileReader|XMLHttpRequest|WebSocket|'
  r'Worker|SharedWorker|ServiceWorker|requestAnimationFrame|'
  r'cancelAnimationFrame|customElements|HTMLElement|SVGElement|ShadowRoot|'
  r'MutationObserver|ResizeObserver|IntersectionObserver|localStorage|'
  r'sessionStorage|indexedDB|File|Image|Audio|HTMLCanvasElement|'
  r'OffscreenCanvas|Response|Request|Headers|FormData|WritableStream|'
  r'TransformStream)\b|'
  r'\bdocument\s*\.\s*(?:querySelector|querySelectorAll|getElementById|'
  r'getElementsBy|createElement|createTextNode|createDocumentFragment|'
  r'body|head|documentElement|activeElement|hidden|cookie|title|'
  r'addEventListener|removeEventListener|dispatchEvent|adoptNode|'
  r'importNode)\b|'
  r'\bwindow\s*\.\s*(?:addEventListener|removeEventListener|postMessage|'
  r'location|document|navigator|localStorage|sessionStorage|'
  r'requestAnimationFrame|cancelAnimationFrame|getComputedStyle|matchMedia|'
  r'open|close|alert|confirm|prompt|NyxSandbox|parent|top|self|frames|'
  r'innerWidth|innerHeight|devicePixelRatio|history|screen)\b|'
  r'\broot\s*\??\.\s*(?:innerHTML|outerHTML|textContent|appendChild|'
  r'replaceChildren|insertBefore|removeChild|append|prepend|querySelector|'
  r'querySelectorAll|addEventListener|style|classList|dataset|'
  r'ownerDocument|shadowRoot|attachShadow)\b',
);

final _esmRelativeSpecifierPattern = RegExp(
  r'''(?:(?:import|export)\s+(?:[^'"]*?\s+from\s+)?|import\s*\(\s*)['"](\.\.?/[^'"]+)['"]''',
);
final _esmDynamicNonLiteralImportPattern = RegExp(
  r'''\bimport\s*\(\s*(?!['"])''',
);

String _resolveRelativeModulePath(String basePath, String specifier) {
  final slash = basePath.lastIndexOf('/');
  final baseDir = slash >= 0 ? basePath.substring(0, slash + 1) : '';
  final raw = '$baseDir$specifier';
  final segments = <String>[];
  for (final part in raw.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (segments.isNotEmpty) segments.removeLast();
    } else {
      segments.add(part);
    }
  }
  return segments.join('/');
}

/// 收集从入口可达的 ESM 源码路径；若存在非字面量动态 import 则保守返回全部文件。
Iterable<String> _collectReachableModulePaths(
  Map<String, Uint8List> files,
  String entry,
) {
  final visited = <String>{};
  final queue = <String>[entry];
  var cursor = 0;
  while (cursor < queue.length) {
    final current = queue[cursor++];
    if (!visited.add(current)) continue;
    final bytes = files[current];
    if (bytes == null) continue;
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      continue;
    }
    if (_esmDynamicNonLiteralImportPattern.hasMatch(text)) {
      return files.keys;
    }
    for (final match in _esmRelativeSpecifierPattern.allMatches(text)) {
      final specifier = match.group(1);
      if (specifier == null) continue;
      final resolved = _resolveRelativeModulePath(current, specifier);
      if (files.containsKey(resolved) && !visited.contains(resolved)) {
        queue.add(resolved);
      }
    }
  }
  return visited;
}

/// 通用无头能力判定：纯逻辑/钩子/编解码插件路由至 QuickJS-NG，不硬编码任何领域插件 ID。
bool isHeadlessQuickJsEligible(PluginRuntimeConfiguration configuration) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  if (!configuration.capabilities.contains('sdk.invoke')) {
    return false;
  }
  if (configuration.css.isNotEmpty) {
    return false;
  }
  for (final excluded in _quickJsExcludedCapabilities) {
    if (configuration.capabilities.contains(excluded)) {
      return false;
    }
  }
  return configuration._program.headlessEligible;
}

bool _scanHeadlessEligibility(Map<String, Uint8List> files, String entry) {
  for (final path in _collectReachableModulePaths(files, entry)) {
    final bytes = files[path];
    if (bytes == null) continue;
    try {
      final text = utf8.decode(bytes, allowMalformed: false);
      // 仅用于序列化注入卡片沙箱帧的源码模块（不直接在本插件进程执行 DOM）跳过扫描。
      if (text.startsWith('// @nyx-sandbox-bridge-module')) continue;
      if (_webViewOnlyGlobalsPattern.hasMatch(text)) return false;
    } on FormatException {
      // 非 UTF-8 二进制资源不参与源码扫描。
    }
  }
  return true;
}

/// 源码扫描结果与不可变程序文件同寿命，不包含任何会话状态。
final class PluginRuntimeProgram {
  PluginRuntimeProgram(
    this.entry,
    Map<String, List<int>> source, {
    bool shareReadOnlyFiles = false,
  }) : files = Map.unmodifiable({
         for (final file in source.entries)
           file.key: shareReadOnlyFiles
               ? _readOnlyFile(file.value)
               : Uint8List.fromList(file.value).asUnmodifiableView(),
       });

  static Uint8List _readOnlyFile(List<int> bytes) {
    if (bytes is! Uint8List) {
      throw ArgumentError('Shared plugin files must be Uint8List views');
    }
    return bytes.asUnmodifiableView();
  }

  final String entry;
  final Map<String, Uint8List> files;
  late final bool headlessEligible = _scanHeadlessEligibility(files, entry);
}

class PluginRuntimeConfiguration {
  PluginRuntimeConfiguration({
    required this.sessionId,
    required this.instanceId,
    required this.epoch,
    required this.entry,
    PluginRuntimeProgram? program,
    List<String> css = const [],
    required Map<String, Uint8List> files,
    required Set<String> capabilities,
    Map<String, Object?> contextSnapshot = const {},
    Map<String, String> initialState = const {},
  }) : _suppliedProgram = program,
       css = List.unmodifiable(css),
       files = program?.files ??
           Map.unmodifiable(
             files.map(
               (key, value) => MapEntry(
                 key,
                 Uint8List.fromList(value).asUnmodifiableView(),
               ),
             ),
           ),
       capabilities = Set.unmodifiable(capabilities),
       _contextJson = jsonEncode(
         capabilities.contains('chat.read') ? contextSnapshot : const {},
       ),
       initialState = Map.unmodifiable(
         capabilities.contains('storage.local')
             ? initialState
             : const <String, String>{},
       ) {
    if (program != null && program.entry != entry) {
      throw ArgumentError('Plugin program entry does not match configuration');
    }
    if (sessionId.isEmpty ||
        instanceId.isEmpty ||
        epoch < 0 ||
        !files.containsKey(entry) ||
        !localPluginAssetPath.hasMatch(entry) ||
        css.any(
          (path) =>
              !localPluginAssetPath.hasMatch(path) ||
              !path.endsWith('.css') ||
              !files.containsKey(path),
        ) ||
        css.toSet().length != css.length ||
        !localPluginCapabilities.containsAll(capabilities)) {
      throw ArgumentError('Invalid plugin configuration or capability');
    }
  }

  final PluginRuntimeProgram? _suppliedProgram;
  PluginRuntimeProgram? _generatedProgram;
  PluginRuntimeProgram get _program {
    final supplied = _suppliedProgram;
    if (supplied != null) return supplied;
    return _generatedProgram ??= PluginRuntimeProgram(entry, files);
  }
  final String sessionId, instanceId, entry;
  final int epoch;
  final List<String> css;
  final Map<String, Uint8List> files;
  final Set<String> capabilities;
  final String _contextJson;
  final Map<String, String> initialState;

  Map<String, Object?> _scope(int run) => {
    'sessionId': sessionId,
    'instanceId': instanceId,
    'sessionEpoch': epoch,
    'run': run,
  };
}

/// 处理方须在真正的 KV 提交点检查 isCurrent()，并按插件实例、会话隔离键空间。
class PluginStorageRequest {
  const PluginStorageRequest._(
    this.configuration,
    this.operation,
    this.key,
    this.value,
    this.isCurrent,
  );
  final PluginRuntimeConfiguration configuration;
  final String operation, key;
  final String? value;
  final bool Function() isCurrent;
}

enum PluginRuntimeState { detached, loading, ready, failed, disposed }

class LocalPluginRuntime
    implements WebHostLifecyclePort, WebHostViewportPort, WebHostMessagePort {
  LocalPluginRuntime({
    required this.configuration,
    required this.isCurrent,
    required this.onStorage,
    this.readContext,
    this.readState,
    this.onGeneration,
    this.onSdk,
    this.onDocumentRevoked,
  });
  final PluginRuntimeConfiguration configuration;
  final bool Function() isCurrent;
  final Future<String?> Function(PluginStorageRequest) onStorage;
  final Map<String, Object?> Function()? readContext;
  final Future<Map<String, String>> Function()? readState;
  final Future<String> Function(PluginGenerationRequest)? onGeneration;
  final Future<Object?> Function(PluginSdkRequest)? onSdk;
  final VoidCallback? onDocumentRevoked;
  int _sdkPending = 0;
  String? _documentLeaseId;
  _PluginGenerationRun? _generation;
  final _state = ValueNotifier(PluginRuntimeState.detached);
  ValueListenable<PluginRuntimeState> get state => _state;
  String? failure;
  _PluginHostBinding? _channel;
  QuickJsLocalPluginRuntime? _quickJs;
  bool _forceWebView = false;
  // 执行标识不取决于 AndroidView；热重启后也不复用仍在原生释放中的绑定。
  static int _nextRuntimeId = 0;
  final String runtimeId =
      'plugin-${DateTime.now().microsecondsSinceEpoch}-${_nextRuntimeId++}';
  bool _allocated = false;
  int _allocationAttempt = 0;
  Future<void>? _starting;
  _PluginHostRun? _hostRun;
  int _run = 0;
  bool _documentRevoked = false;
  bool _disposed = false;
  final _events = <_PluginPendingEvent>[];
  int _eventUnits = 0;
  int? _eventRun;
  int? _drainingRun;

  /// 当前运行实例是否托管在 QuickJS-NG 无头引擎中。
  bool get usesQuickJs => _quickJs != null;

  WebHostInstance _instanceFor(int run) => (
    scope: (
      sessionId: configuration.sessionId,
      epoch: configuration.epoch,
      generation: run,
    ),
    instanceId: '$runtimeId-${configuration.instanceId}',
  );

  bool _ownsRun(_PluginHostRun hostRun) =>
      identical(_hostRun, hostRun) &&
      (hostRun.quickJs != null
          ? identical(_quickJs, hostRun.quickJs)
          : identical(_channel, hostRun.channel)) &&
      currentInstance == hostRun.instance;

  // 插件未声明挂起、视口或定向消息原生命令，适配器不会经 invoke 下发命令。
  AndroidWebHostAdapter _createAdapter(_PluginHostRun hostRun) =>
      AndroidWebHostAdapter(
        instance: hostRun.instance,
        isCurrent: () => !_disposed && _ownsRun(hostRun) && isCurrent(),
        stop: () => _stopSharedInstance(hostRun),
        invoke: (method, arguments) async =>
            throw const WebHostException('unavailable'),
      );

  AndroidWebHostAdapter? _adapter(WebHostInstance instance) {
    final hostRun = _hostRun;
    return hostRun != null && hostRun.instance == instance && _ownsRun(hostRun)
        ? hostRun.adapter
        : null;
  }

  Future<void> _stopSharedInstance(_PluginHostRun hostRun) {
    if (!_ownsRun(hostRun)) return Future<void>.value();
    _terminateRun(hostRun);
    return _stopNative(hostRun);
  }

  // 原生按完整 scope 停止；异步完成只归属捕获的旧 run，不再写运行时状态。
  Future<void> _stopNative(_PluginHostRun hostRun) {
    final quickJs = hostRun.quickJs;
    if (quickJs != null) {
      return hostRun.stopping ??= quickJs.dispose();
    }
    return hostRun.stopping ??= hostRun.channel!.host.stop(
      jsonEncode(configuration._scope(hostRun.instance.scope.generation)),
    );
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
  Future<void> disposeInstance(WebHostInstance instance) {
    final hostRun = _hostRun;
    if (hostRun == null || hostRun.instance != instance || !_ownsRun(hostRun)) {
      return Future<void>.value();
    }
    _terminateRun(hostRun, lifecycle: WebHostLifecycleState.disposed);
    hostRun.adapter.close();
    return _stopNative(hostRun);
  }

  @override
  Future<bool> updateViewport(
    WebHostInstance instance,
    WebHostViewport viewport,
  ) =>
      _adapter(instance)?.updateViewport(instance, viewport) ??
      Future.value(false);

  @override
  void setMessageHandler(
    WebHostInstance instance,
    WebHostMessageHandler? handler,
  ) => _adapter(instance)?.setMessageHandler(instance, handler);

  @override
  Future<bool> dispatchMessage(WebHostMessage message) async {
    final adapter = _hostRun?.adapter;
    if (!_live(_run) ||
        adapter == null ||
        message.request != null ||
        !adapter.admits(message) ||
        message.capability != 'chat.read' ||
        !configuration.capabilities.contains('chat.read')) {
      return false;
    }
    final accepted = await publish(message.name, message.payload);
    return accepted && adapter.admits(message);
  }

  WebHostInstance get currentInstance => _instanceFor(_run);

  WebHostDocumentIdentity _pluginDocumentIdentity(
    WebHostInstance instance,
    String documentLeaseId,
  ) {
    // Native state carries the document lease; this opaque URI names the host
    // document internally and is never used as an author-frame origin grant.
    final hostOrigin = 'nyx-plugin://$runtimeId';
    return WebHostDocumentIdentity(
      instance: instance,
      revision: instance.scope.generation,
      frameId: 'plugin-main',
      documentUrl:
          '$hostOrigin/${Uri.encodeComponent(instance.instanceId)}/$documentLeaseId',
      documentLeaseId: documentLeaseId,
      origin: hostOrigin,
      isMainFrame: true,
    );
  }

  void _clearEvents() {
    final events = _events.toList();
    _events.clear();
    _eventUnits = 0;
    for (final event in events) {
      if (!event.result.isCompleted) event.result.complete(false);
    }
  }

  bool _live(int run) {
    final hostRun = _hostRun;
    return !_disposed &&
        hostRun != null &&
        hostRun.terminal == null &&
        _ownsRun(hostRun) &&
        _run == run &&
        isCurrent() &&
        (_state.value == PluginRuntimeState.loading ||
            _state.value == PluginRuntimeState.ready);
  }

  void _revokeDocument() {
    if (_documentRevoked) return;
    _documentRevoked = true;
    _documentLeaseId = null;
    _sdkPending = 0;
    try {
      onDocumentRevoked?.call();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: '插件运行时',
          context: ErrorDescription('撤销插件文档时'),
        ),
      );
    }
  }

  // 先封闭业务准入并撤租约，再通知观察者；原生 stop 的等待不延长写入权限。
  void _terminateRun(
    _PluginHostRun hostRun, {
    WebHostLifecycleState lifecycle = WebHostLifecycleState.stopped,
    String? reason,
  }) {
    if (!_ownsRun(hostRun) || hostRun.terminal != null) return;
    hostRun.terminal = lifecycle;
    _eventRun = null;
    _clearEvents();
    _cancelGeneration();
    failure = reason;
    hostRun.adapter.invalidateDocuments();
    _revokeDocument();
    unawaited(_stopNative(hostRun).catchError((Object _) {}));
    if (!_ownsRun(hostRun)) return;
    try {
      if (lifecycle == WebHostLifecycleState.disposed) {
        hostRun.adapter.close();
      } else {
        hostRun.adapter.publishLifecycle(
          lifecycle,
          failure: reason == null ? null : WebHostFailure(reason),
        );
      }
    } finally {
      if (_ownsRun(hostRun) && !_disposed) {
        _state.value = reason == null
            ? PluginRuntimeState.detached
            : PluginRuntimeState.failed;
      }
    }
  }

  void _failRun(int run, String reason) {
    if (kDebugMode) {
      debugPrint(
      'NyxImportTrace runtime ${configuration.instanceId} failed=$reason',
    );
    }
    if (!_live(run)) return;
    final hostRun = _hostRun!;
    _terminateRun(
      hostRun,
      lifecycle: WebHostLifecycleState.failed,
      reason: reason,
    );
  }

  /// 可见 surface 只能引用已分配的执行实例，挂载不启动或重新加载脚本。
  Map<String, Object?>? get surfaceCreationParams =>
      _allocated &&
          !_disposed &&
          _channel != null &&
          configuration.capabilities.contains('ui.render')
      ? {...localPluginCreationParams, 'runtimeId': _channel!._suffix}
      : null;

  /// 由会话执行管理器启动，不要求存在任何 AndroidView。
  Future<void> start() {
    if (_disposed || !isCurrent()) return Future<void>.value();
    return _starting ??= _startExecution();
  }

  Future<void> _startExecution() async {
    if (!_forceWebView && isHeadlessQuickJsEligible(configuration)) {
      await _startQuickJsExecution();
      return;
    }
    await _startWebViewExecution();
  }

  Future<void> _startQuickJsExecution() async {
    if (_disposed || !isCurrent()) return;
    final previous = _hostRun;
    if (previous != null) {
      _terminateRun(previous, lifecycle: WebHostLifecycleState.disposed);
      previous.adapter.close();
      if (!identical(_hostRun, previous) || _disposed || !isCurrent()) return;
    }

    final run = ++_run;
    _documentRevoked = false;
    _eventRun = null;
    _clearEvents();
    failure = null;
    _state.value = PluginRuntimeState.loading;

    late final QuickJsLocalPluginRuntime quickJs;
    Map<String, Object?> snapshot = const {};
    Map<String, String> initialState = configuration.initialState;
    try {
      final stateReader = readState;
      if (configuration.capabilities.contains('storage.local') &&
          stateReader != null) {
        initialState = await stateReader().timeout(const Duration(seconds: 15));
      }
      if (_disposed || _run != run || !isCurrent()) return;
      if (configuration.capabilities.contains('chat.read')) {
        snapshot = readContext?.call() ?? const {};
      }
      if (_disposed || _run != run || !isCurrent()) return;
    } on Exception {
      if (!_disposed && _run == run && isCurrent()) {
        failure = 'start_failed';
        _state.value = PluginRuntimeState.failed;
      }
      return;
    }

    quickJs = QuickJsLocalPluginRuntime(
      instanceId: configuration.instanceId,
      entry: configuration.entry,
      files: configuration.files,
      capabilities: configuration.capabilities,
      contextSnapshot: snapshot,
      initialState: initialState,
      isCurrent: () => _live(run),
      onStorage: (operation, key, value, current) => onStorage(
        PluginStorageRequest._(configuration, operation, key, value, current),
      ),
      onSdk: onSdk == null
          ? null
          : (operation, arguments, current) => onSdk!(
              PluginSdkRequest(
                operation: operation,
                arguments: arguments,
                isDocumentCurrent: current,
              ),
            ),
      onGeneration: onGeneration == null
          ? null
          : (spec, current, cancelled, publishDelta) => onGeneration!(
              PluginGenerationRequest(
                spec: spec,
                isCurrent: current,
                cancelled: cancelled,
                publishDelta: publishDelta,
              ),
            ),
      onReady: (leaseId) => _onQuickJsReady(run, leaseId),
      onFailed: (reason) => _failRun(run, reason),
      maxContextUnits: localPluginMaxContextUnits,
    );

    final hostRun = _PluginHostRun(_instanceFor(run), quickJs: quickJs);
    _quickJs = quickJs;
    _hostRun = hostRun;
    _documentLeaseId = quickJs.documentLeaseId;
    final adapter = hostRun.adapter = _createAdapter(hostRun);
    if (!_live(run)) {
      _quickJs = null;
      _hostRun = null;
      _documentLeaseId = null;
      adapter.close();
      unawaited(quickJs.dispose().catchError((Object _) {}));
      return;
    }
    _eventRun = run;
    adapter.publishLifecycle(WebHostLifecycleState.loading);

    try {
      await quickJs.start();
    } on QuickJsLibraryUnavailableException catch (error) {
      debugPrint(
        '[nyx-qjs] library unavailable for ${configuration.instanceId} '
        '(${error.message}), falling back to WebView',
      );
      await _fallbackToWebViewFromQuickJs(run, hostRun, quickJs);
    } on Object catch (error) {
      if (!quickJs.hasInvokedSdk && _live(run)) {
        debugPrint(
          '[nyx-qjs] startup failed before SDK call for '
          '${configuration.instanceId} ($error), falling back to WebView',
        );
        await _fallbackToWebViewFromQuickJs(run, hostRun, quickJs);
      } else if (_live(run)) {
        debugPrint(
          '[nyx-qjs] startup failed after SDK call for '
          '${configuration.instanceId}: $error',
        );
        _failRun(run, 'start_failed');
      }
    } finally {
      if (_run == run && !_live(run)) _clearEvents();
    }
  }

  Future<void> _fallbackToWebViewFromQuickJs(
    int run,
    _PluginHostRun hostRun,
    QuickJsLocalPluginRuntime quickJs,
  ) async {
    unawaited(quickJs.dispose().catchError((Object _) {}));
    if (_disposed || !identical(_hostRun, hostRun) || _run != run) return;
    hostRun.terminal = WebHostLifecycleState.disposed;
    hostRun.adapter.close();
    _quickJs = null;
    _hostRun = null;
    _documentLeaseId = null;
    _eventRun = null;
    _forceWebView = true;
    if (!isCurrent()) return;
    await _startWebViewExecution();
  }

  void _onQuickJsReady(int run, String documentLeaseId) {
    final hostRun = _hostRun;
    if (!_live(run) ||
        hostRun == null ||
        !_pluginDocumentLeasePattern.hasMatch(documentLeaseId) ||
        !hostRun.adapter.observeDocument(
          _pluginDocumentIdentity(hostRun.instance, documentLeaseId),
        )) {
      return;
    }
    _documentLeaseId = documentLeaseId;
    _state.value = PluginRuntimeState.ready;
    if (!_live(run)) return;
    hostRun.adapter.publishLifecycle(WebHostLifecycleState.ready);
    unawaited(_drainEvents(run));
  }

  Future<void> _startWebViewExecution() async {
    final channel = _PluginHostBinding('$runtimeId-${++_allocationAttempt}');
    _channel = channel;
    channel.listen(_receive);
    _state.value = PluginRuntimeState.loading;
    try {
      await channel.allocate().timeout(const Duration(seconds: 15));
      if (_disposed || !identical(_channel, channel) || !isCurrent()) {
        channel.close();
        if (!_disposed && identical(_channel, channel)) {
          _channel = null;
          _starting = null;
          _state.value = PluginRuntimeState.detached;
        }
        return;
      }
      _allocated = true;
      await reload();
    } on Exception {
      if (!_disposed && identical(_channel, channel)) {
        _revokeDocument();
        failure = 'runtime_unavailable';
        _state.value = PluginRuntimeState.failed;
      }
      channel.close();
    }
  }

  /// 在同一执行绑定内替换 WebView 或重建无头运行时；旧 run 的异步结果立即失效。
  Future<void> reload() async {
    if (_disposed || !isCurrent()) return;
    if (_quickJs != null ||
        (!_allocated &&
            !_forceWebView &&
            isHeadlessQuickJsEligible(configuration))) {
      _starting = null;
      await _startQuickJsExecution();
      return;
    }
    if (!_allocated) {
      _starting = null;
      await start();
      return;
    }
    final channel = _channel;
    if (channel == null) return;
    final previous = _hostRun;
    if (previous != null) {
      _terminateRun(previous, lifecycle: WebHostLifecycleState.disposed);
      previous.adapter.close();
      if (!identical(_hostRun, previous) ||
          !identical(_channel, channel) ||
          _disposed ||
          !isCurrent()) {
        return;
      }
    } else if (_run != 0) {
      final run = _run;
      _revokeDocument();
      if (_run != run ||
          _hostRun != null ||
          !identical(_channel, channel) ||
          _disposed ||
          !isCurrent()) {
        return;
      }
    }
    final run = ++_run;
    final hostRun = _PluginHostRun(_instanceFor(run), channel: channel);
    _hostRun = hostRun;
    _documentRevoked = false;
    final adapter = hostRun.adapter = _createAdapter(hostRun);
    _eventRun = null;
    _clearEvents();
    failure = null;
    _state.value = PluginRuntimeState.loading;
    if (!_live(run)) return;
    adapter.publishLifecycle(WebHostLifecycleState.loading);
    try {
      // 重试和重新挂载都读取已发布状态，不复用创建实例时的旧快照。
      final stateReader = readState;
      final initialState =
          configuration.capabilities.contains('storage.local') &&
              stateReader != null
          ? await stateReader().timeout(const Duration(seconds: 15))
          : configuration.initialState;
      if (!_live(run)) return;
      final snapshot = configuration.capabilities.contains('chat.read')
          ? readContext?.call()
          : null;
      if (!_live(run)) return;
      // 此前的变更已包含在启动快照中，不再重复投递。
      _eventRun = run;
      // 作者文件按原路径与字节传输；可信 SDK 由原生宿主在独立 host 路径提供。
      final files = <String, Uint8List>{...configuration.files};
      await channel.host
          .start(
            web_host.WebHostPluginStartMessage(
              sessionId: configuration.sessionId,
              instanceId: configuration.instanceId,
              sessionEpoch: configuration.epoch,
              run: run,
              entry: configuration.entry,
              css: configuration.css,
              files: files,
              capabilities: configuration.capabilities.toList(),
              contextJson: snapshot == null
                  ? configuration._contextJson
                  : jsonEncode(snapshot),
              initialState: initialState,
            ),
          )
          .timeout(const Duration(seconds: 15));
    } on Exception {
      if (_live(run)) {
        _failRun(run, 'start_failed');
      }
    } finally {
      if (_run == run && !_live(run)) _clearEvents();
    }
  }

  Future<Object?> _receive(String method, String arguments) async {
    final run = _run;
    if (arguments.length > localPluginMaxContextUnits) {
      throw PlatformException(code: 'invalid_parameters');
    }
    final Map<String, dynamic> m;
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      m = decoded;
    } on FormatException {
      throw PlatformException(code: 'invalid_parameters');
    }
    final cap = m['capability'];
    final lifecycleMessage = method == 'state' && cap == 'runtime.lifecycle';
    if (!_live(run) ||
        (!lifecycleMessage && !configuration.capabilities.contains(cap)) ||
        !configuration._scope(run).entries.every((e) => m[e.key] == e.value)) {
      throw PlatformException(code: 'stale_or_denied');
    }
    if (method == 'sdk' || (method == 'state' && m['state'] == 'ready')) {
      final lease = m['documentLeaseId'];
      if (lease is! String ||
          !_pluginDocumentLeasePattern.hasMatch(lease) ||
          (_documentLeaseId != null && _documentLeaseId != lease)) {
        throw PlatformException(code: 'stale_or_denied');
      }
      _documentLeaseId = lease;
    }
    if (method == 'sdk' && cap == 'sdk.invoke') {
      final operation = m['operation'];
      final arguments = m['arguments'];
      final handle = onSdk;
      if (operation is! String ||
          operation.length > 128 ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9.]*$').hasMatch(operation) ||
          arguments is! Map<String, dynamic>) {
        throw PlatformException(code: 'invalid_parameters');
      }
      if (handle == null) throw PlatformException(code: 'sdk_unavailable');
      if (_sdkPending >= 64) throw PlatformException(code: 'sdk_busy');
      final lease = _documentLeaseId;
      _sdkPending++;
      bool current() => _live(run) && lease == _documentLeaseId;
      try {
        final result = await handle(
          PluginSdkRequest(
            operation: operation,
            arguments: arguments,
            isDocumentCurrent: current,
          ),
        ).timeout(const Duration(seconds: 29));
        if (!current()) throw PlatformException(code: 'stale_or_denied');
        final encoded = jsonEncode(result);
        if (encoded.length > localPluginMaxContextUnits ||
            utf8.encode(encoded).length > localPluginMaxContextUnits * 4) {
          throw PlatformException(code: 'response_too_large');
        }
        return encoded;
      } on PlatformException {
        rethrow;
      } on TimeoutException {
        throw PlatformException(code: 'sdk_timeout');
      } on Object {
        throw PlatformException(
          code: current() ? 'sdk_unavailable' : 'stale_or_denied',
        );
      } finally {
        if (_run == run && _documentLeaseId == lease && _sdkPending > 0) {
          _sdkPending--;
        }
      }
    }
    if (lifecycleMessage) {
      final status = m['state'];
      if (status == 'ready') {
        final hostRun = _hostRun;
        final documentLeaseId = m['documentLeaseId'];
        if (!_live(run) ||
            hostRun == null ||
            documentLeaseId is! String ||
            !_pluginDocumentLeasePattern.hasMatch(documentLeaseId) ||
            !hostRun.adapter.observeDocument(
              _pluginDocumentIdentity(hostRun.instance, documentLeaseId),
            )) {
          throw PlatformException(code: 'stale_or_denied');
        }
        _state.value = PluginRuntimeState.ready;
        if (!_live(run)) throw PlatformException(code: 'stale_or_denied');
        hostRun.adapter.publishLifecycle(WebHostLifecycleState.ready);
        unawaited(_drainEvents(run));
      } else {
        if (kDebugMode) {
          unawaited(
            writeTakeoverDebug({
              'status': status,
              'detail': m.toString(),
            }, name: 'nyx-runtime-debug.json'),
          );
        }
        _failRun(
          run,
          const {
                'activation_timeout',
                'renderer_gone',
                'load_failed',
                'navigation_denied',
              }.contains(status)
              ? status as String
              : 'plugin_failed',
        );
        return null;
      }
      return null;
    }
    if (method == 'generation' && cap == localPluginGenerationCapability) {
      return _receiveGeneration(m, run);
    }
    final op = m['method'], key = m['key'], value = m['value'];
    if (method != 'storage' ||
        cap != 'storage.local' ||
        (op != 'get' && op != 'set') ||
        key is! String ||
        !RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(key) ||
        (op == 'set' && value is! String)) {
      throw PlatformException(code: 'unsupported_request');
    }
    try {
      final result = await onStorage(
        PluginStorageRequest._(
          configuration,
          op as String,
          key,
          op == 'set' ? value as String : null,
          () => _live(run),
        ),
      );
      if (!_live(run)) {
        throw StateError('invalid result');
      }
      return op == 'get' ? result : null;
    } catch (_) {
      if (!_live(run)) throw PlatformException(code: 'stale_or_denied');
      throw PlatformException(code: 'storage_unavailable');
    }
  }

  Future<Object?> _receiveGeneration(
    Map<String, Object?> message,
    int run,
  ) async {
    final method = message['method'];
    final id = message['id'];
    if (id is! int || id <= 0) {
      throw PlatformException(code: 'invalid_parameters');
    }
    if (_state.value != PluginRuntimeState.ready) {
      throw PlatformException(code: 'generation_not_ready');
    }
    if (method == 'stopGeneration') {
      if (_generation?.id == id) _generation?.cancel();
      return null;
    }
    final handle = onGeneration;
    if (handle == null || (method != 'generate' && method != 'generateRaw')) {
      throw PlatformException(code: 'generation_unavailable');
    }
    if (_generation != null) throw PlatformException(code: 'generation_busy');
    final PluginGenerationSpec spec;
    try {
      spec = PluginGenerationSpec.decode(
        message['config'],
        raw: method == 'generateRaw',
      );
    } on FormatException {
      throw PlatformException(code: 'invalid_parameters');
    }
    final job = _PluginGenerationRun(id);
    Future<void>? lastDelta;
    _generation = job;
    bool current() =>
        _live(run) &&
        _state.value == PluginRuntimeState.ready &&
        identical(_generation, job) &&
        !job.ended.isCompleted;
    try {
      final text = await Future.any<String>([
        handle(
          PluginGenerationRequest(
            spec: spec,
            isCurrent: current,
            cancelled: job.ended.future,
            publishDelta: (text) {
              if (!spec.stream || !current()) return;
              lastDelta = _channel!.host
                  .generationDelta(
                    jsonEncode({
                      ...configuration._scope(run),
                      'id': id,
                      'text': text,
                    }),
                  )
                  .catchError((Object _) {});
            },
          ),
        ),
        job.ended.future.then<String>(
          (_) => throw PlatformException(code: 'generation_cancelled'),
        ),
      ]);
      await Future.any<void>([
        lastDelta ?? Future<void>.value(),
        job.ended.future.then<void>(
          (_) => throw PlatformException(code: 'generation_cancelled'),
        ),
      ]);
      if (!current()) throw PlatformException(code: 'generation_cancelled');
      return text;
    } finally {
      if (identical(_generation, job)) _generation = null;
      job.cancel();
    }
  }

  void _cancelGeneration() {
    final job = _generation;
    _generation = null;
    job?.cancel();
  }

  /// SDK 回调在 activate 阶段也可回传；原生仍验证完整文档租约与作用域。
  Future<bool> publishSdk(Map<String, Object?> payload) async {
    final run = _run;
    final quickJs = _quickJs;
    if (quickJs != null) {
      if (!_live(run) || !configuration.capabilities.contains('sdk.invoke')) {
        return false;
      }
      return quickJs.publishSdk(payload);
    }
    final channel = _channel;
    final lease = _documentLeaseId;
    if (channel == null ||
        lease == null ||
        !_live(run) ||
        !configuration.capabilities.contains('sdk.invoke')) {
      return false;
    }
    final encoded = jsonEncode({
      ...configuration._scope(run),
      'documentLeaseId': lease,
      'epoch': configuration.epoch,
      'generation': run,
      'capability': 'sdk.invoke',
      'name': 'sdk.event',
      'payload': payload,
    });
    if (encoded.length > localPluginMaxContextUnits ||
        utf8.encode(encoded).length > localPluginMaxContextUnits * 4) {
      return false;
    }
    // 单次投递超时仅向调用方报错，不撤销整份插件运行时；原生明确拒绝或传输失效才终止文档。
    final watch = kDebugMode ? (Stopwatch()..start()) : null;
    try {
      await channel.host.event(encoded).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      if (kDebugMode) {
        debugPrint(
          'NyxImportTrace publishSdk timeout ${configuration.instanceId} '
          'type=${payload['type']} id=${payload['id']} '
          'len=${encoded.length} ms=${watch?.elapsedMilliseconds}',
        );
      }
      rethrow;
    } on Exception catch (error) {
      if (kDebugMode) {
        debugPrint(
          'NyxImportTrace publishSdk failed ${configuration.instanceId} '
          'type=${payload['type']} id=${payload['id']} '
          'len=${encoded.length} ms=${watch?.elapsedMilliseconds} '
          'error=$error',
        );
      }
      if (_live(run) && _documentLeaseId == lease) {
        _failRun(run, 'event_failed');
      }
      rethrow;
    }
    return _live(run) && _documentLeaseId == lease;
  }

  /// 仅在同一已启动 run 内缓冲，ready 后与实时事件共用有界串行队列。
  Future<bool> publish(String name, Map<String, Object?> payload) async {
    final run = _run;
    if (_eventRun != run ||
        !_live(run) ||
        !configuration.capabilities.contains('chat.read')) {
      return false;
    }
    if (!const {
          'draft.changed',
          'turn.saved',
          'reply.completed',
        }.contains(name) ||
        (name == 'draft.changed' &&
            (payload.length != 1 || payload['text'] is! String))) {
      throw ArgumentError('Unsupported plugin event');
    }
    // 编码即冻结，不能在 ready 时重新读取已经变化的消息或草稿。
    final encoded = jsonEncode({
      ...configuration._scope(run),
      'name': name,
      'payload': payload,
      'capability': 'chat.read',
    });
    if (encoded.length > localPluginMaxContextUnits) return false;
    final isDraft = name == 'draft.changed';
    // 只合并相邻的待投递草稿，不让草稿跨过已保存消息或替换在途事件。
    if (isDraft &&
        _events.length > (_drainingRun == run ? 1 : 0) &&
        _events.last.isDraft) {
      final previous = _events.removeLast();
      _eventUnits -= previous.encoded.length;
      previous.result.complete(false);
    }
    if (_events.length >= 64 ||
        _eventUnits + encoded.length > localPluginMaxContextUnits) {
      if (isDraft) return false;
      _failRun(run, 'event_overflow');
      return false;
    }
    final frozenPayload = Map<String, Object?>.unmodifiable(payload);
    final event = _PluginPendingEvent(
      name: name,
      payload: frozenPayload,
      encoded: encoded,
      isDraft: isDraft,
    );
    _events.add(event);
    _eventUnits += encoded.length;
    unawaited(_drainEvents(run));
    return event.result.future;
  }

  Future<void> _drainEvents(int run) async {
    if (_drainingRun == run ||
        !_live(run) ||
        _state.value != PluginRuntimeState.ready) {
      return;
    }
    _drainingRun = run;
    try {
      while (_live(run) &&
          _state.value == PluginRuntimeState.ready &&
          _events.isNotEmpty) {
        final event = _events.first;
        final quickJs = _quickJs;
        if (quickJs != null) {
          await quickJs
              .publishEvent(event.name, event.payload)
              .timeout(const Duration(seconds: 10));
        } else {
          await _channel!.host
              .event(event.encoded)
              .timeout(const Duration(seconds: 10));
        }
        if (!_live(run)) return;
        _events.removeAt(0);
        _eventUnits -= event.encoded.length;
        if (!event.result.isCompleted) event.result.complete(true);
      }
    } on Exception {
      _failRun(run, 'event_failed');
    } finally {
      if (_drainingRun == run) _drainingRun = null;
      if (_run == run && !_live(run)) _clearEvents();
    }
  }

  void _releaseExecution() {
    final channel = _channel;
    final quickJs = _quickJs;
    final hostRun = _hostRun;
    if (channel == null && quickJs == null && hostRun == null) {
      _revokeDocument();
      return;
    }
    if (hostRun != null) {
      _terminateRun(hostRun);
    } else {
      _revokeDocument();
    }
    if (!identical(_channel, channel) ||
        !identical(_quickJs, quickJs) ||
        !identical(_hostRun, hostRun)) {
      return;
    }
    _run++;
    _channel = null;
    _quickJs = null;
    _allocated = false;
    _hostRun = null;
    channel?.close();
    if (quickJs != null && hostRun == null) {
      unawaited(quickJs.dispose().catchError((Object _) {}));
    }
    hostRun?.adapter.close();
    if (!_disposed &&
        _channel == null &&
        _quickJs == null &&
        _hostRun == null) {
      _state.value = PluginRuntimeState.detached;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _releaseExecution();
    _state.value = PluginRuntimeState.disposed;
    _state.dispose();
  }
}

// 每次挂载独占终态和原生停止 Future，换代后的回执只引用旧资源。
final class _PluginHostRun {
  _PluginHostRun(this.instance, {this.channel, this.quickJs});

  final WebHostInstance instance;
  final _PluginHostBinding? channel;
  final QuickJsLocalPluginRuntime? quickJs;
  late final AndroidWebHostAdapter adapter;
  WebHostLifecycleState? terminal;
  Future<void>? stopping;
}

/// 执行实例独占的 Pigeon 控制端；分配与释放由平台管理器完成。
final class _PluginHostBinding implements web_host.NyxPluginHostCallbackApi {
  _PluginHostBinding(this._suffix)
    : host = web_host.NyxPluginHostApi(messageChannelSuffix: _suffix) {
    // 原生创建可能在 listen 之前回调；先注册处理器，关闭状态下回错误应答。
    web_host.NyxPluginHostCallbackApi.setUp(
      this,
      messageChannelSuffix: _suffix,
    );
  }

  static final _manager = web_host.NyxPluginRuntimeManagerApi();
  final String _suffix;
  final web_host.NyxPluginHostApi host;
  Future<void>? _allocation;
  bool _closed = false;
  int _pending = 0;
  Future<Object?> Function(String method, String arguments)? _receive;

  Future<void> allocate() => _allocation ??= _manager.create(_suffix);

  void listen(
    Future<Object?> Function(String method, String arguments) receive,
  ) {
    _receive = receive;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _receive = null;
    unawaited(_teardown());
  }

  /// 通道在进程内保持注册；关闭后回调统一回错误应答，
  /// 不再注销处理器，避免在途 Pigeon 调用收到 null 回复。
  Future<void> _teardown() async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (_pending > 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // 原生 create/dispose 同在主线程串行提交；回收不等待可能丢失的 create 回执。
    await _manager.dispose(_suffix).catchError((Object _) {});
  }

  Future<Object?> _dispatch(String method, String arguments) {
    if (_closed || _receive == null) {
      throw PlatformException(code: 'stale_or_denied');
    }
    _pending++;
    return Future<Object?>.sync(() => _receive!(method, arguments))
        .whenComplete(() => _pending--);
  }

  @override
  Future<void> state(String messageJson) async {
    await _dispatch('state', messageJson);
  }

  @override
  Future<String?> storage(String messageJson) async =>
      await _dispatch('storage', messageJson) as String?;

  @override
  Future<String> sdk(String messageJson) async =>
      (await _dispatch('sdk', messageJson) as String?) ?? 'null';

  @override
  Future<String> generation(String messageJson) async =>
      (await _dispatch('generation', messageJson) as String?) ?? '';
}

// 队列项只保留已冻结的当前 run 协议，不携带可变会话对象。
final class _PluginPendingEvent {
  _PluginPendingEvent({
    required this.name,
    required this.payload,
    required this.encoded,
    required this.isDraft,
  });
  final String name;
  final Map<String, Object?> payload;
  final String encoded;
  final bool isDraft;
  final result = Completer<bool>();
}

final class _PluginGenerationRun {
  _PluginGenerationRun(this.id);

  final int id;
  final ended = Completer<void>();

  void cancel() {
    if (!ended.isCompleted) ended.complete();
  }
}
