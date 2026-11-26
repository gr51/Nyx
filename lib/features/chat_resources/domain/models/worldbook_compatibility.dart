// 保存世界书原始文档与外部字段投影，并明确当前不能执行的世界书策略。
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

/// Opaque JSON is interpreted only in the data layer, never executed.
final class WorldbookSource {
  const WorldbookSource({required this.document, required this.projectedName});
  final String document;
  final String projectedName;

  @override
  bool operator ==(Object other) => other is WorldbookSource &&
      other.document == document && other.projectedName == projectedName;

  @override
  int get hashCode => Object.hash(document, projectedName);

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
  final bool characterFilter;
  final bool generationTypeFilter;
  final List<String> triggers;
  final String outletName;

  /// Unsupported entries do not consume budget or affect groups/timing.
  List<WorldbookUnsupportedStrategy> get unsupportedStrategies => [
    if (position == WorldbookExternalPosition.beforeAuthorNote ||
        position == WorldbookExternalPosition.afterAuthorNote)
      WorldbookUnsupportedStrategy.authorNotePosition,
    if (position == WorldbookExternalPosition.outlet)
      WorldbookUnsupportedStrategy.outlet,
    if (position == WorldbookExternalPosition.unknown)
      WorldbookUnsupportedStrategy.unknownPosition,
    if (matchSources.isNotEmpty)
      WorldbookUnsupportedStrategy.additionalMatchSources,
    if (vectorized) WorldbookUnsupportedStrategy.vectorMatching,
    if (useGroupScoring) WorldbookUnsupportedStrategy.groupScoring,
    if (characterFilter) WorldbookUnsupportedStrategy.characterFilter,
    if (generationTypeFilter) WorldbookUnsupportedStrategy.generationTypeFilter,
    if (automationId.isNotEmpty) WorldbookUnsupportedStrategy.automation,
  ];

  WorldbookEntryCompatibility copyWith({
    WorldbookExternalPosition? Function()? position,
    num? Function()? recursionDelayLevel,
    bool? useProbability,
    Set<WorldbookMatchSource>? matchSources,
    String? automationId,
    bool? vectorized,
    bool? useGroupScoring,
  }) => WorldbookEntryCompatibility(
    document: document,
    sourceKey: sourceKey,
    position: position == null ? this.position : position(),
    recursionDelayLevel: recursionDelayLevel == null
        ? this.recursionDelayLevel : recursionDelayLevel(),
    useProbability: useProbability ?? this.useProbability,
    matchSources: matchSources ?? this.matchSources,
    automationId: automationId ?? this.automationId,
    vectorized: vectorized ?? this.vectorized,
    useGroupScoring: useGroupScoring ?? this.useGroupScoring,
    characterFilter: characterFilter,
    generationTypeFilter: generationTypeFilter,
    triggers: triggers,
    outletName: outletName,
  );

  List<Object?> get _values => [
    document, sourceKey, position, recursionDelayLevel, useProbability,
    automationId, vectorized, useGroupScoring, characterFilter,
    generationTypeFilter, outletName,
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
