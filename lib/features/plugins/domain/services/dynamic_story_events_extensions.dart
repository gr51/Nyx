// 动态剧情事件插件的扩展点示例：导入、导出、卡运行时、消息渲染、提示与回复处理、会话层。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../extensions/nyx_plugin_extensions.dart';
import 'nyx_plugin_sdk.dart';

/// 在插件启动时登记全部扩展点；登记本身不读写存储、不注入提示。
final class DynamicStoryEventsExtensions {
  DynamicStoryEventsExtensions(this.nyx);

  final NyxPluginHostContext nyx;

  /// 文件格式标识，导入与导出共用。
  static const format = 'nyx.story-events';
  static const storageKey = 'last-reply';
  static const eventTag = 'story-event';

  /// 最近一次回复处理提取到的事件；供会话层展示。
  final List<String> _events = [];
  String? _attachedCard;

  void register() {
    final ext = nyx.extensions;
    ext.registerImporter(_StoryEventImporter());
    ext.registerExporter(_StoryEventExporter(this));
    ext.registerCardRuntime(_StoryCardRuntime(this));
    ext.registerPromptProcessor(_StoryPromptProcessor());
    ext.registerReplyProcessor(_StoryReplyProcessor(this));
    ext.registerMessageRenderer(_StoryMessageRenderer());
    ext.registerSessionLayer(_StoryLayer(this, NyxSessionLayerKind.floating));
    ext.registerSessionLayer(_StoryLayer(this, NyxSessionLayerKind.fullscreen));
  }

  String _summary() {
    final lines = [
      if (_attachedCard != null) '已接管角色卡：$_attachedCard',
      if (_events.isEmpty) '暂无剧情事件',
      for (final event in _events) '- $event',
    ];
    return lines.join('\n');
  }

  /// 匹配回复中的 `<story-event>…</story-event>` 片段。
  static final eventPattern = RegExp(
    '<$eventTag>([\\s\\S]{1,400}?)</$eventTag>',
  );
}

/// 将 `{"format":"nyx.story-events","phrases":[...]}` 导入为快捷短语。
final class _StoryEventImporter implements NyxImporter {
  @override
  String get id => 'story-events';
  @override
  String get label => '剧情事件短语';
  @override
  int get priority => 0;

  @override
  NyxImportResult? tryImport(String fileName, List<int> bytes) {
    if (bytes.length > 256 * 1024) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
    if (decoded is! Map ||
        decoded['format'] != DynamicStoryEventsExtensions.format ||
        decoded['events'] is! List) {
      return null;
    }
    final resources = <CatalogResource>[
      for (final item in (decoded['events'] as List).whereType<Map>().take(64))
        if (item['title'] case final String title
            when title.trim().isNotEmpty && title.length <= 80)
          if (item['event'] case final String event
              when event.trim().isNotEmpty && event.length <= 1200)
            QuickPhrase(
              id: newOpaqueId(),
              name: title.trim(),
              actionName: title.trim(),
              text: event.trim(),
            ),
    ];
    return resources.isEmpty ? null : NyxImportResult(resources: resources);
  }
}

/// 导出当前会话已推演的剧情事件历史，格式可被导入器读回。
final class _StoryEventExporter implements NyxExporter {
  _StoryEventExporter(this.owner);
  final DynamicStoryEventsExtensions owner;

  @override
  String get id => 'story-events';
  @override
  String get label => '导出剧情事件';
  @override
  String get fileName => 'story-events.json';
  @override
  String get mimeType => 'application/json';

  @override
  Future<List<int>> export() async {
    final scope = await owner.nyx.variables.readScope(NyxVariableScope.chat);
    final record = scope['dynamicStoryEvents'];
    final history = record is Map && record['history'] is List
        ? (record['history'] as List).whereType<Map>()
        : const <Map>[];
    return utf8.encode(jsonEncode({
      'format': DynamicStoryEventsExtensions.format,
      'events': [
        for (final item in history)
          {'title': item['title'], 'event': item['event']},
      ],
    }));
  }
}

/// 示例卡运行时：声明 `story-events` 协议，或卡片 requires 指向本插件时接管。
final class _StoryCardRuntime implements NyxCardRuntime {
  _StoryCardRuntime(this.owner);
  final DynamicStoryEventsExtensions owner;

  @override
  String get pluginId => owner.nyx.pluginId;
  @override
  Set<String> get protocols => const {'story-events'};

  @override
  void attach(NyxCardRuntimeRequest request) {
    owner._attachedCard = request.cardId;
  }
}

/// 把插件片段中的事件标签换成模型可读的说明，避免标签原样进入请求。
final class _StoryPromptProcessor implements NyxPromptProcessor {
  @override
  String get id => 'story-event-tags';
  @override
  int get priority => 0;

  @override
  List<String> process(List<String> fragments) => [
    for (final fragment in fragments)
      fragment.replaceAllMapped(
        DynamicStoryEventsExtensions.eventPattern,
        (match) => '剧情事件：${match[1]!.trim()}',
      ),
  ];
}

/// 从已保存的回复中提取 `<story-event>` 标签，记入插件私有存储。
final class _StoryReplyProcessor implements NyxReplyProcessor {
  _StoryReplyProcessor(this.owner);
  final DynamicStoryEventsExtensions owner;

  @override
  String get id => 'story-event-extract';
  @override
  int get priority => 0;

  @override
  Future<void> onReply(NyxReplyContext context) async {
    final text = context.text;
    if (text == null) return;
    final events = [
      for (final match
          in DynamicStoryEventsExtensions.eventPattern.allMatches(text).take(8))
        match[1]!.trim(),
    ];
    if (events.isEmpty) return;
    owner._events
      ..clear()
      ..addAll(events);
    await owner.nyx.storage.set(
      DynamicStoryEventsExtensions.storageKey,
      jsonEncode({'messageId': context.messageId, 'events': events}),
    );
  }
}

/// 含事件标签的楼层改为引用块展示，其余楼层交回核心渲染。
final class _StoryMessageRenderer implements NyxMessageRenderer {
  @override
  String get id => 'story-event-quote';
  @override
  int get priority => 0;

  @override
  NyxRenderedContent? render(NyxMessageRenderContext context) {
    if (context.isStreaming ||
        !DynamicStoryEventsExtensions.eventPattern.hasMatch(context.text)) {
      return null;
    }
    return NyxMarkdownContent(context.text.replaceAllMapped(
      DynamicStoryEventsExtensions.eventPattern,
      (match) => '\n\n> 剧情事件：${match[1]!.trim()}\n\n',
    ));
  }
}

final class _StoryLayer implements NyxSessionLayer {
  _StoryLayer(this.owner, this.kind);
  final DynamicStoryEventsExtensions owner;

  @override
  final NyxSessionLayerKind kind;
  @override
  String get id => kind.name;
  @override
  String get label =>
      kind == NyxSessionLayerKind.floating ? '剧情事件' : '剧情事件全览';
  @override
  String get iconName => kind == NyxSessionLayerKind.floating ? 'star' : 'info';

  @override
  NyxRenderedContent build() => NyxMarkdownContent(owner._summary());
}
