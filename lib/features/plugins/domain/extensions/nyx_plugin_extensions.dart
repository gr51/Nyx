// 定义插件扩展点接口（导入导出、卡运行时、消息渲染、提示与回复处理、会话层）及依赖判定。
import 'dart:async';

import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/stories/domain/models/chat_import_draft.dart';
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
export 'package:nyx/features/stories/domain/models/chat_import_draft.dart';

import '../models/plugin_abi_v2.dart';
import '../models/plugin_version.dart';
import 'nyx_script_sandbox.dart';

export 'nyx_script_sandbox.dart';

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

/// 可执行的独立文档，只能连接宿主为内容来源插件绑定的沙箱运行时。
final class NyxScriptSandboxContent extends NyxRenderedContent {
  const NyxScriptSandboxContent(this.document);
  final NyxScriptSandboxDocument document;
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
  NyxImportResult({
    this.character,
    this.chat,
    List<CatalogResource> resources = const [],
  }) : resources = List.unmodifiable(resources);

  final CharacterImportDraft? character;
  final ChatImportDraft? chat;
  final List<CatalogResource> resources;

  bool get isEmpty => character == null && chat == null && resources.isEmpty;
}

/// 导出器出现在当前会话的聊天文件菜单中。
abstract interface class NyxExporter {
  String get id;
  String get label;
  String get fileName;
  String get mimeType;
  Future<List<int>> export();
}

/// 导出器显式请求当前会话的冻结文档，由聊天文件菜单发起。
abstract interface class NyxConversationExporter implements NyxExporter {
  bool get includeConversation;

  Future<List<int>> exportConversation(
    List<int> document, {
    required bool Function() isCurrent,
  });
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

/// 可选的文本改写扩展；声明 handlesRegex 的运行时接管提示词阶段的正则。
abstract interface class NyxCardTextRewriter {
  Future<List<String>> rewriteTexts(
    List<({String text, String placement, int? depth})> texts, {
    required String stage,
  });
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
    this.isCurrent,
    this.revoked,
  });
  final String cardId;
  final String protocol;
  final String? requires;

  /// 宿主绑定本次挂载或界面请求的有效期，不接受脚本自行声明身份。
  final bool Function()? isCurrent;
  final Future<void>? revoked;
}

/// 卡运行时判定结果；[runtime] 为 null 表示所需插件未启用。
final class NyxCardRuntimeResolution {
  const NyxCardRuntimeResolution(
    this.pluginId,
    this.runtime, {
    this.registrationToken,
    this.handlesWorldbooks = false,
    this.handlesRegex = false,
  });
  final String pluginId;
  final NyxCardRuntime? runtime;
  final bool handlesWorldbooks;
  final bool handlesRegex;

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

/// 安装清单中的映射声明版本范围，历史 ID 列表接受任意依赖版本。
bool installationDependencyAcceptsVersion(
  Map<String, Object?>? contributions,
  String dependencyId,
  String version,
) => switch (contributions?['dependencies']) {
  final List<Object?> ids => ids.contains(dependencyId),
  final Map<Object?, Object?> constraints =>
    constraints[dependencyId] is String &&
        acceptsPluginDependencyVersion(
          version,
          constraints[dependencyId] as String,
        ),
  _ => false,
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
/// 依赖缺失、准入不通过、处于循环中或依赖了上述插件的条目整组剔除。
List<T> runnableInDependencyOrder<T>(
  Iterable<T> items, {
  required String Function(T item) idOf,
  required Iterable<String> Function(T item) dependenciesOf,
  bool Function(T item, T dependency)? dependencyAllowed,
}) {
  final pending = items.toList();
  final byId = {for (final item in pending) idOf(item): item};
  final placed = <String>{};
  final ordered = <T>[];
  var progressed = true;
  while (progressed && pending.isNotEmpty) {
    progressed = false;
    final ready = [
      for (final item in pending)
        if (dependenciesOf(item).every(
          (id) =>
              placed.contains(id) &&
              (dependencyAllowed == null ||
                  dependencyAllowed(item, byId[id] as T)),
        ))
          item,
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

  Future<void> Function()? applicationReady;

  final _items = <(String, String, Object?), _RegisteredImporter>{};

  List<_RegisteredImporter> get _ordered {
    final active = <(String, String), _RegisteredImporter>{};
    for (final item in _items.values) {
      final key = (item.pluginId, item.value.id);
      if (item.applicationScoped || active[key]?.applicationScoped != true) {
        active[key] = item;
      }
    }
    return active.values.toList()
      ..sort((a, b) => b.value.priority.compareTo(a.value.priority));
  }

  List<NyxImporter> get importers => [for (final item in _ordered) item.value];

  /// 同一插件与导入器 ID 再登记会替换旧导入器。
  void register(
    String pluginId,
    NyxImporter importer, {
    Object? owner,
    bool applicationScoped = false,
  }) => _items[(pluginId, importer.id, owner)] = _RegisteredImporter(
    pluginId,
    importer,
    owner,
    applicationScoped,
  );

  /// 只注销指定来源插件的一个导入器。
  bool unregister(String pluginId, String importerId, {Object? owner}) =>
      _items.remove((pluginId, importerId, owner)) != null;

  void unregisterPlugin(String pluginId, {Object? owner}) => _items.removeWhere(
    (key, _) => key.$1 == pluginId && (owner == null || key.$3 == owner),
  );

  /// 依次询问导入器；单个导入器抛错时跳过，继续询问下一个。
  Future<(NyxImporter, NyxImportResult)?> resolve(
    String fileName,
    List<int> bytes, {
    bool Function(NyxImportResult)? accepts,
  }) async {
    final resolved = await resolveWithLease(fileName, bytes, accepts: accepts);
    if (resolved == null || !resolved.isCurrent()) return null;
    return (resolved.importer, resolved.result);
  }

  Future<
    ({NyxImporter importer, NyxImportResult result, bool Function() isCurrent})?
  >
  resolveWithLease(
    String fileName,
    List<int> bytes, {
    bool Function(NyxImportResult)? accepts,
    void Function(Object error)? onError,
  }) async {
    await applicationReady?.call();
    for (final registration in _ordered) {
      final importer = registration.value;
      final key = (registration.pluginId, importer.id, registration.owner);
      bool isCurrent() => identical(_items[key], registration);
      if (!isCurrent()) continue;
      try {
        final result = await importer.tryImport(fileName, bytes);
        if (isCurrent() &&
            result != null &&
            !result.isEmpty &&
            (accepts == null || accepts(result))) {
          return (importer: importer, result: result, isCurrent: isCurrent);
        }
      } on Object catch (error) {
        onError?.call(error);
        continue;
      }
    }
    return null;
  }
}

final class _RegisteredImporter {
  const _RegisteredImporter(
    this.pluginId,
    this.value,
    this.owner,
    this.applicationScoped,
  );

  final String pluginId;
  final NyxImporter value;
  final Object? owner;
  final bool applicationScoped;
}
