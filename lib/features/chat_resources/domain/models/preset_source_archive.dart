// 保存预设原文归档与版本化的提示词身份绑定，供数据层重建编辑基线。
/// The recipe used when assigning [PresetSourceArchive.promptIds], not the catalog
/// format. The original recipe omitted prompts whose triggers excluded send.
enum PresetSourceBindingVersion { normalOnly, generationModes }

final class PresetSourceArchive {
  PresetSourceArchive({
    required this.document,
    required List<String> promptIds,
    this.characterId,
    this.bindingVersion = PresetSourceBindingVersion.normalOnly,
    Map<String, String?>? promptIdentifiers,
    Iterable<({int index, String document})> regexCompanions = const [],
  }) : promptIds = List.unmodifiable(promptIds),
       regexCompanions = List.unmodifiable(regexCompanions),
       promptIdentifiers = promptIdentifiers == null
           ? null
           : Map.unmodifiable(promptIdentifiers);

  static const maxBytes = 2 * 1024 * 1024;
  static const maxCharacterId = 96;

  /// Opaque archival text; only the data-layer codec may interpret it.
  final String document;

  /// IDs of the original compiled prompts, in their original compiled order.
  /// These also retain the identity of prompts subsequently deleted by edits.
  final List<String> promptIds;

  /// Null selects the shared order, never the first unrelated character.
  final String? characterId;
  final PresetSourceBindingVersion bindingVersion;

  /// Original preset regex entries in source order; only the format plugin parses them.
  final List<({int index, String document})> regexCompanions;

  /// Complete bindings for normalized definitions, including deleted rows.
  /// A null map identifies the historical single-order representation.
  final Map<String, String?>? promptIdentifiers;

  PresetSourceArchive remapIds(Map<String, String> ids) => PresetSourceArchive(
    document: document,
    promptIds: [for (final id in promptIds) ids[id] ?? id],
    characterId: characterId,
    bindingVersion: bindingVersion,
    promptIdentifiers: promptIdentifiers == null
        ? null
        : {
            for (final entry in promptIdentifiers!.entries)
              ids[entry.key] ?? entry.key: entry.value,
          },
    regexCompanions: regexCompanions,
  );

  @override
  bool operator ==(Object other) =>
      other is PresetSourceArchive &&
      other.document == document &&
      other.characterId == characterId &&
      other.bindingVersion == bindingVersion &&
      _sameRegexCompanions(other.regexCompanions, regexCompanions) &&
      _sameBindings(other.promptIdentifiers, promptIdentifiers) &&
      other.promptIds.length == promptIds.length &&
      Iterable.generate(promptIds.length)
          .every((index) => other.promptIds[index] == promptIds[index]);

  @override
  int get hashCode => Object.hash(
    document,
    characterId,
    bindingVersion,
    Object.hashAll(
      regexCompanions.map((item) => Object.hash(item.index, item.document)),
    ),
    promptIdentifiers == null
        ? null
        : Object.hashAllUnordered(
            promptIdentifiers!.entries.map(
              (entry) => Object.hash(entry.key, entry.value),
            ),
          ),
    Object.hashAll(promptIds),
  );

  @override
  String toString() => 'PresetSourceArchive(<redacted>)';
}

bool _sameRegexCompanions(
  List<({int index, String document})> a,
  List<({int index, String document})> b,
) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every(
      (index) =>
          a[index].index == b[index].index &&
          a[index].document == b[index].document,
    );

bool _sameBindings(Map<String, String?>? a, Map<String, String?>? b) =>
    a == null || b == null
    ? a == b
    : a.length == b.length &&
          a.entries.every(
            (entry) => b.containsKey(entry.key) && b[entry.key] == entry.value,
          );

/// Static diagnostics use fixed field names and array positions only. They
/// never contain identifiers, prompt text, URLs or arbitrary external keys.
final class PresetCompatibilityDiagnostic {
  const PresetCompatibilityDiagnostic(
    this.field, {
    this.promptIndex,
    this.orderIndex,
  });

  final String field;
  final int? promptIndex;
  final int? orderIndex;

  @override
  String toString() => 'PresetCompatibilityDiagnostic(<redacted>)';
}
