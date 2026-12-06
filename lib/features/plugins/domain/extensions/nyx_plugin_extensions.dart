// 定义插件扩展点接口（导入导出、卡运行时、消息渲染、提示与回复处理、会话层）及依赖判定。
import 'dart:async';

import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

export 'package:nyx/features/rules/domain/services/rule_import_detector.dart'
    show
        RuleImportBlockInterpreter,
        RuleImportBlockResult,
        RuleImportNodeResult,
        RuleImportDeclaration;
export 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart'
    show NativeStatusHudSource;
export 'package:nyx/features/stories/domain/services/reply_variable_projection.dart'
    show
        ReplyVariableProjector,
        ReplyVariableProjectorFactory,
        ReplyDirectiveStripper;

import '../models/plugin_abi_v2.dart';

/// 回复回放投影扩展。纯同步投影不访问平台，注册只在整个插件启动成功后发布。
/// 脚本桥必须提供等价的可重放实现，不能用异步事件后的变量快照冒充投影。
final class NyxReplyVariableProjection {
  const NyxReplyVariableProjection({
    required this.id,
    required this.create,
    required this.stripDirectives,
  });

  final String id;
  final ReplyVariableProjectorFactory create;
  final ReplyDirectiveStripper stripDirectives;
}

/// 插件提供的展示内容。领域层不依赖 Flutter，原生控件以不透明构建函数传递，
/// 由展示层把参数当作 BuildContext、把返回值当作 Widget 使用。
sealed class NyxRenderedContent {
  const NyxRenderedContent();
}

/// Markdown 正文，沿用聊天正文渲染器。
final class NyxMarkdownContent extends NyxRenderedContent {
  const NyxMarkdownContent(this.markdown);
  final String markdown;
}

/// HTML 片段，由宿主沙箱化的 HTML 渲染路径展示（WebView 类插件使用）。
final class NyxHtmlContent extends NyxRenderedContent {
  const NyxHtmlContent(this.html);
  final String html;
}

/// 一方 Flutter 插件的原生控件：`(BuildContext) => Widget`。
final class NyxWidgetContent extends NyxRenderedContent {
  const NyxWidgetContent(this.build);
  final Object Function(Object context) build;
}

/// 导入器在内置解析器无法识别文件时按优先级依次询问，返回 null 表示不处理。
abstract interface class NyxImporter {
  String get id;
  String get label;
  int get priority;
  FutureOr<NyxImportResult?> tryImport(String fileName, List<int> bytes);
}

/// 导入结果复用资源目录模型，确认后与内置导入走同一追加流程。
final class NyxImportResult {
  NyxImportResult({required List<CatalogResource> resources})
    : resources = List.unmodifiable(resources);
  final List<CatalogResource> resources;
}

/// 导出器出现在当前会话的聊天文件菜单中。
abstract interface class NyxExporter {
  String get id;
  String get label;
  String get fileName;
  String get mimeType;
  Future<List<int>> export();
}

/// 卡运行时：角色卡声明需要的插件接管其脚本和界面，核心只判断插件是否在场。
abstract interface class NyxCardRuntime {
  /// 接管卡片的插件 ID。
  String get pluginId;

  /// 卡片的运行协议名（例如 `tavernCompatibility`）。
  Set<String> get protocols;

  /// 宿主确认插件已启用后交出卡片，插件接管其脚本与界面。
  FutureOr<void> attach(NyxCardRuntimeRequest request);
}

/// 可选的卡片界面扩展；与执行实例分离，未提供时保留宿主会话界面。
/// 内容由通用卡片承载链展示，插件无需在应用组合根另登记私有展示实现。
abstract interface class NyxCardRuntimeSurface implements NyxCardRuntime {
  FutureOr<NyxRenderedContent?> buildSurface(NyxCardRuntimeRequest request);
}

/// 角色卡对运行时的描述，`requires` 为显式指定的插件 ID。
final class NyxCardRuntimeRequest {
  const NyxCardRuntimeRequest({
    required this.cardId,
    required this.protocol,
    this.requires,
  });
  final String cardId;
  final String protocol;
  final String? requires;
}

/// 卡运行时判定结果；[runtime] 为 null 表示所需插件未启用。
final class NyxCardRuntimeResolution {
  const NyxCardRuntimeResolution(
    this.pluginId,
    this.runtime, {
    this.registrationToken,
  });
  final String pluginId;
  final NyxCardRuntime? runtime;

  /// 当前注册的不透明身份；即使重新登记同一运行时对象也会变化。
  final Object? registrationToken;
  bool get enabled => runtime != null;
}

/// 提示词处理器在请求装配时按优先级依次调用，可增删改片段。
abstract interface class NyxPromptProcessor {
  String get id;
  int get priority;
  FutureOr<List<String>> process(List<String> fragments);
}

/// 回复保存后的上下文。
final class NyxReplyContext {
  const NyxReplyContext({
    required this.sessionId,
    required this.serial,
    this.turnId,
    this.messageId,
    this.text,
  });
  final String sessionId;
  final int serial;
  final String? turnId;
  final String? messageId;
  final String? text;
}

/// 回复处理器在回复保存后按优先级依次调用，用于提取结构化事件、改写变量。
abstract interface class NyxReplyProcessor {
  String get id;
  int get priority;
  Future<void> onReply(NyxReplyContext context);
}

/// 渲染上下文只含当前楼层的展示数据。
final class NyxMessageRenderContext {
  const NyxMessageRenderContext({
    required this.messageId,
    required this.role,
    required this.text,
    required this.isStreaming,
  });
  final String? messageId;
  final String role;
  final String text;
  final bool isStreaming;
}

/// 消息渲染器按优先级询问，首个返回内容的渲染器替换该楼层正文。
abstract interface class NyxMessageRenderer {
  String get id;
  int get priority;
  FutureOr<NyxRenderedContent?> render(NyxMessageRenderContext context);
}

enum NyxSessionLayerKind { floating, fullscreen }

/// 会话层：浮动入口在聊天上方常驻，全屏层由入口或插件动作打开。
abstract interface class NyxSessionLayer {
  String get id;
  String get label;
  String get iconName;
  NyxSessionLayerKind get kind;
  FutureOr<NyxRenderedContent> build();
}

/// 注册表中的扩展条目，带来源插件 ID 以便宿主隔离异常。
final class NyxRegisteredExtension<T> {
  const NyxRegisteredExtension(this.pluginId, this.value, this.priority);
  final String pluginId;
  final T value;
  final int priority;
}

/// 按优先级降序、插件 ID 升序稳定排序。
List<NyxRegisteredExtension<T>> sortExtensions<T>(
  Iterable<NyxRegisteredExtension<T>> items,
) => List.unmodifiable(
  items.toList()..sort((a, b) {
    final priority = b.priority.compareTo(a.priority);
    return priority != 0 ? priority : a.pluginId.compareTo(b.pluginId);
  }),
);

/// 返回 [dependencies] 中未启用的插件 ID，顺序与声明一致。
List<String> missingDependencies(
  Iterable<String> dependencies,
  Set<String> enabledIds,
) => [
  for (final id in dependencies)
    if (!enabledIds.contains(id)) id,
];

/// 返回发布清单里缺失依赖的插件 ID。
List<String> missingManifestDependencies(
  PluginManifestV2 manifest,
  Set<String> enabledIds,
) => missingDependencies(manifest.contributions.dependencies.keys, enabledIds);

/// v1 安装清单在 contributions.dependencies 中声明依赖插件 ID，兼容列表与映射两种写法。
List<String> installationDependencyIds(Map<String, Object?>? contributions) =>
    switch (contributions?['dependencies']) {
      final List<Object?> ids => ids.whereType<String>().toList(),
      final Map<Object?, Object?> ids => ids.keys.whereType<String>().toList(),
      _ => const [],
    };

/// 返回直接或间接依赖 [pluginId] 的插件 ID（不含自身），顺序与 [dependencies] 一致。
/// 停用 [pluginId] 时这些插件需一并停用。
List<String> dependentPlugins(
  String pluginId,
  Map<String, Iterable<String>> dependencies,
) {
  final removed = {pluginId};
  var grew = true;
  while (grew) {
    grew = false;
    for (final entry in dependencies.entries) {
      if (!removed.contains(entry.key) && entry.value.any(removed.contains)) {
        removed.add(entry.key);
        grew = true;
      }
    }
  }
  return [
    for (final id in dependencies.keys)
      if (id != pluginId && removed.contains(id)) id,
  ];
}

/// 按依赖拓扑顺序返回可运行的条目：依赖先于依赖方，同层保持输入顺序。
/// 依赖缺失、依赖未在场、处于循环中或依赖了上述插件的条目整组剔除。
List<T> runnableInDependencyOrder<T>(
  Iterable<T> items, {
  required String Function(T item) idOf,
  required Iterable<String> Function(T item) dependenciesOf,
}) {
  final pending = items.toList();
  final placed = <String>{};
  final ordered = <T>[];
  var progressed = true;
  while (progressed && pending.isNotEmpty) {
    progressed = false;
    final ready = [
      for (final item in pending)
        if (dependenciesOf(item).every(placed.contains)) item,
    ];
    for (final item in ready) {
      pending.remove(item);
      placed.add(idOf(item));
      ordered.add(item);
      progressed = true;
    }
  }
  return ordered;
}

/// 会话外的导入器目录。插件经扩展点登记、租约撤销时移除，智能导入按优先级询问。
final class NyxImporterRegistry {
  NyxImporterRegistry._();

  static final instance = NyxImporterRegistry._();

  final _items = <String, NyxRegisteredExtension<NyxImporter>>{};

  List<NyxImporter> get importers => [
    for (final item in sortExtensions(_items.values)) item.value,
  ];

  /// 同一插件与导入器 ID 再登记会替换旧导入器。
  void register(String pluginId, NyxImporter importer) =>
      _items['$pluginId/${importer.id}'] = NyxRegisteredExtension(
        pluginId,
        importer,
        importer.priority,
      );

  /// 只注销指定来源插件的一个导入器。
  bool unregister(String pluginId, String importerId) =>
      _items.remove('$pluginId/$importerId') != null;

  void unregisterPlugin(String pluginId) =>
      _items.removeWhere((_, item) => item.pluginId == pluginId);

  /// 依次询问导入器；单个导入器抛错时跳过，继续询问下一个。
  Future<(NyxImporter, NyxImportResult)?> resolve(
    String fileName,
    List<int> bytes,
  ) async {
    for (final importer in importers) {
      try {
        final result = await importer.tryImport(fileName, bytes);
        if (result != null && result.resources.isNotEmpty) {
          return (importer, result);
        }
      } on Object {
        continue;
      }
    }
    return null;
  }
}
