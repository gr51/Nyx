// 定义局部插件运行时的不可变配置、请求模型与无头 QuickJS-NG 路由判定。
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'plugin_generation_request.dart';
import 'script_sandbox/android_sandbox_view.dart' show sandboxSurfaceViewType;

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
  return configuration.program.headlessEligible;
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
       files =
           program?.files ??
           Map.unmodifiable(
             files.map(
               (key, value) => MapEntry(
                 key,
                 Uint8List.fromList(value).asUnmodifiableView(),
               ),
             ),
           ),
       capabilities = Set.unmodifiable(capabilities),
       contextJson = jsonEncode(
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
  PluginRuntimeProgram get program {
    final supplied = _suppliedProgram;
    if (supplied != null) return supplied;
    return _generatedProgram ??= PluginRuntimeProgram(entry, files);
  }

  final String sessionId, instanceId, entry;
  final int epoch;
  final List<String> css;
  final Map<String, Uint8List> files;
  final Set<String> capabilities;
  final String contextJson;
  final Map<String, String> initialState;

  Map<String, Object?> scopeForRun(int run) => {
    'sessionId': sessionId,
    'instanceId': instanceId,
    'sessionEpoch': epoch,
    'run': run,
  };
}

/// 处理方须在真正的 KV 提交点检查 isCurrent()，并按插件实例、会话隔离键空间。
class PluginStorageRequest {
  const PluginStorageRequest({
    required this.configuration,
    required this.operation,
    required this.key,
    required this.value,
    required this.isCurrent,
  });
  final PluginRuntimeConfiguration configuration;
  final String operation, key;
  final String? value;
  final bool Function() isCurrent;
}

enum PluginRuntimeState { detached, loading, ready, failed, disposed }
