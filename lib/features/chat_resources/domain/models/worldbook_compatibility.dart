// 保存世界书原始文档、外部位置和扫描来源，并隔离当前不能执行的策略。
import 'prompt_generation_mode.dart';
import 'worldbook_book_setting.dart';
import 'worldbook_character_filter.dart';

enum WorldbookExternalPosition { beforeAuthorNote, afterAuthorNote, outlet, unknown }

enum WorldbookMatchSource {
  characterDescription,
  characterPersonality,
  characterDepthPrompt,
  scenario,
  creatorNotes,
  personaDescription,
}

enum WorldbookUnsupportedStrategy {
  authorNotePosition,
  outlet,
  unknownPosition,
  additionalMatchSources,
  vectorMatching,
  groupScoring,
  characterFilter,
  generationTypeFilter,
  automation,
}

/// 保留原文；运行时仅使用数据层提取的类型化设置。
final class WorldbookSource {
  const WorldbookSource({
    required this.document,
    required this.projectedName,
    this.bookSettings = const WorldbookBookSettings.defaults(),
  });
  final String document;
  final String projectedName;
  final WorldbookBookSettings bookSettings;

  @override
  bool operator ==(Object other) => other is WorldbookSource &&
      other.document == document &&
      other.projectedName == projectedName &&
      other.bookSettings == bookSettings;

  @override
  int get hashCode => Object.hash(document, projectedName, bookSettings);

  @override
  String toString() => 'WorldbookSource(<redacted>)';
}

final class WorldbookEntryCompatibility {
  WorldbookEntryCompatibility({
    this.document,
    this.sourceKey,
    this.position,
    this.recursionDelayLevel,
    this.useProbability = true,
    Set<WorldbookMatchSource> matchSources = const {},
    this.automationId = '',
    this.vectorized = false,
    this.useGroupScoring = false,
    this.characterFilter = false,
    this.characterFilterRule,
    this.generationTypeFilter = false,
    List<String> triggers = const [],
    this.outletName = '',
  }) : matchSources = Set.unmodifiable(matchSources),
       triggers = List.unmodifiable(triggers);

  const WorldbookEntryCompatibility.none()
    : document = null,
      sourceKey = null,
      position = null,
      recursionDelayLevel = null,
      useProbability = true,
      matchSources = const {},
      automationId = '',
      vectorized = false,
      useGroupScoring = false,
      characterFilter = false,
      characterFilterRule = null,
      generationTypeFilter = false,
      triggers = const [],
      outletName = '';

  const WorldbookEntryCompatibility.unsupported({
    this.position,
    this.matchSources = const {},
    this.vectorized = false,
    this.useGroupScoring = false,
    this.characterFilter = false,
    this.generationTypeFilter = false,
  }) : document = null,
       sourceKey = null,
       recursionDelayLevel = null,
       useProbability = true,
       automationId = '',
       characterFilterRule = null,
       triggers = const [],
       outletName = '';

  final String? document;
  /// Original object key, or decimal list index; unrelated to Nyx identity.
  final String? sourceKey;
  /// Null uses the existing native position projection.
  final WorldbookExternalPosition? position;
  /// ST numeric priority tier, not a count of recursion passes.
  final num? recursionDelayLevel;
  final bool useProbability;
  final Set<WorldbookMatchSource> matchSources;
  /// Identifier only; importing it never executes automation.
  final String automationId;
  final bool vectorized;
  final bool useGroupScoring;

  /// 仅当旧版或外部筛选无法解释时为真，此时词条不参与生成。
  final bool characterFilter;
  final WorldbookCharacterFilter? characterFilterRule;
  final bool generationTypeFilter;
  final List<String> triggers;
  final String outletName;

  bool get hasGenerationFilter => generationTypeFilter || triggers.isNotEmpty;

  List<PromptGenerationMode> get supportedGenerationModes => [
    for (final mode in PromptGenerationMode.values)
      if (triggers.contains(mode.externalName)) mode,
  ];

  bool runsFor(PromptGenerationMode mode) =>
      !hasGenerationFilter || triggers.contains(mode.externalName);

  /// Unsupported entries do not consume budget or affect groups/timing.
  List<WorldbookUnsupportedStrategy> get unsupportedStrategies => [
    if (position == WorldbookExternalPosition.outlet &&
        (outletName.trim().isEmpty || outletName != outletName.trim() ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(outletName)))
      WorldbookUnsupportedStrategy.outlet,
    if (position == WorldbookExternalPosition.unknown)
      WorldbookUnsupportedStrategy.unknownPosition,
    if (vectorized) WorldbookUnsupportedStrategy.vectorMatching,
    if (characterFilter) WorldbookUnsupportedStrategy.characterFilter,
    if (hasGenerationFilter && supportedGenerationModes.isEmpty)
      WorldbookUnsupportedStrategy.generationTypeFilter,
    if (automationId.isNotEmpty) WorldbookUnsupportedStrategy.automation,
  ];

  WorldbookEntryCompatibility copyWith({
    String? Function()? document,
    String? Function()? sourceKey,
    WorldbookExternalPosition? Function()? position,
    num? Function()? recursionDelayLevel,
    bool? useProbability,
    Set<WorldbookMatchSource>? matchSources,
    String? automationId,
    bool? vectorized,
    bool? useGroupScoring,
    WorldbookCharacterFilter? Function()? characterFilterRule,
    String? outletName,
  }) => WorldbookEntryCompatibility(
    document: document == null ? this.document : document(),
    sourceKey: sourceKey == null ? this.sourceKey : sourceKey(),
    position: position == null ? this.position : position(),
    recursionDelayLevel: recursionDelayLevel == null
        ? this.recursionDelayLevel : recursionDelayLevel(),
    useProbability: useProbability ?? this.useProbability,
    matchSources: matchSources ?? this.matchSources,
    automationId: automationId ?? this.automationId,
    vectorized: vectorized ?? this.vectorized,
    useGroupScoring: useGroupScoring ?? this.useGroupScoring,
    characterFilter: characterFilter,
    characterFilterRule: characterFilterRule == null
        ? this.characterFilterRule : characterFilterRule(),
    generationTypeFilter: generationTypeFilter,
    triggers: triggers,
    outletName: outletName ?? this.outletName,
  );

  List<Object?> get _values => [
    document, sourceKey, position, recursionDelayLevel, useProbability,
    automationId, vectorized, useGroupScoring, characterFilter,
    characterFilterRule, generationTypeFilter, outletName,
  ];

  @override
  bool operator ==(Object other) => other is WorldbookEntryCompatibility &&
      _values.indexed.every((pair) => pair.$2 == other._values[pair.$1]) &&
      matchSources.length == other.matchSources.length &&
      matchSources.containsAll(other.matchSources) &&
      triggers.length == other.triggers.length &&
      triggers.indexed.every((pair) => pair.$2 == other.triggers[pair.$1]);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(_values), Object.hashAllUnordered(matchSources),
    Object.hashAll(triggers),
  );

  @override
  String toString() => 'WorldbookEntryCompatibility(<redacted>)';
}
