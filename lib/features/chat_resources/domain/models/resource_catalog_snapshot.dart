// 定义不含平台依赖的共享聊天资源及某一修订的不可变目录快照。
import 'dart:math';

enum ResourceKind { preset, worldbook, regex, quickPhrase }

/// IDs are opaque: changing a name never changes identity, and a new item with
/// the same name does not inherit any session bindings.
String newResourceId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

sealed class CatalogResource {
  const CatalogResource({
    required this.id,
    required this.name,
    this.revision = 0,
  });
  final String id;
  final String name;
  final int revision;
  ResourceKind get kind;
  CatalogResource withRevision(int revision);
}

final class Preset extends CatalogResource {
  const Preset({
    required super.id,
    required super.name,
    required this.systemPrompt,
    super.revision,
  });
  final String systemPrompt;
  @override
  ResourceKind get kind => ResourceKind.preset;
  @override
  Preset withRevision(int revision) => Preset(
    id: id,
    name: name,
    systemPrompt: systemPrompt,
    revision: revision,
  );
}

final class Worldbook extends CatalogResource {
  Worldbook({
    required super.id,
    required super.name,
    required List<WorldbookEntry> entries,
    super.revision,
  }) : entries = List.unmodifiable(entries);
  final List<WorldbookEntry> entries;
  @override
  ResourceKind get kind => ResourceKind.worldbook;
  @override
  Worldbook withRevision(int revision) =>
      Worldbook(id: id, name: name, entries: entries, revision: revision);
}

final class WorldbookEntry {
  WorldbookEntry({
    required this.id,
    required List<String> keys,
    required this.content,
    this.constant = false,
    this.enabled = true,
  }) : keys = List.unmodifiable(keys);
  final String id;
  final List<String> keys;
  final String content;
  final bool constant;
  final bool enabled;
}

final class RegexRule extends CatalogResource {
  const RegexRule({
    required super.id,
    required super.name,
    required this.pattern,
    required this.replacement,
    this.enabled = true,
    this.order = 0,
    super.revision,
  });
  final String pattern;
  final String replacement;
  final bool enabled;
  final int order;
  @override
  ResourceKind get kind => ResourceKind.regex;
  @override
  RegexRule withRevision(int revision) => RegexRule(
    id: id,
    name: name,
    pattern: pattern,
    replacement: replacement,
    enabled: enabled,
    order: order,
    revision: revision,
  );
}

final class QuickPhrase extends CatalogResource {
  const QuickPhrase({
    required super.id,
    required super.name,
    required this.actionName,
    required this.text,
    super.revision,
  });
  final String actionName;
  final String text;
  @override
  ResourceKind get kind => ResourceKind.quickPhrase;
  @override
  QuickPhrase withRevision(int revision) => QuickPhrase(
    id: id,
    name: name,
    actionName: actionName,
    text: text,
    revision: revision,
  );
}

final class ResourceCatalogSnapshot {
  ResourceCatalogSnapshot({
    List<Preset> presets = const [],
    List<Worldbook> worldbooks = const [],
    List<RegexRule> regexRules = const [],
    List<QuickPhrase> quickPhrases = const [],
    this.defaultPresetId,
    this.revision = 0,
  }) : presets = List.unmodifiable(presets),
       worldbooks = List.unmodifiable(worldbooks),
       regexRules = List.unmodifiable(regexRules),
       quickPhrases = List.unmodifiable(quickPhrases);

  final List<Preset> presets;
  final List<Worldbook> worldbooks;
  final List<RegexRule> regexRules;
  final List<QuickPhrase> quickPhrases;
  final String? defaultPresetId;
  final int revision;

  List<CatalogResource> resources(ResourceKind kind) => switch (kind) {
    ResourceKind.preset => presets,
    ResourceKind.worldbook => worldbooks,
    ResourceKind.regex => regexRules,
    ResourceKind.quickPhrase => quickPhrases,
  };
}
