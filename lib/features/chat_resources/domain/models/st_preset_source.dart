// 保存预设原文与版本化的提示词身份绑定，供数据层重建编辑基线。
/// The recipe used when assigning [StPresetSource.promptIds], not the catalog
/// format. The original recipe omitted prompts whose triggers excluded send.
enum StPresetBindingVersion { normalOnly, generationModes }

final class StPresetSource {
  StPresetSource({
    required this.document,
    required List<String> promptIds,
    this.characterId,
    this.bindingVersion = StPresetBindingVersion.normalOnly,
  }) : promptIds = List.unmodifiable(promptIds);

  static const maxBytes = 2 * 1024 * 1024;
  static const maxCharacterId = 96;

  /// Opaque archival text; only the data-layer codec may interpret it.
  final String document;

  /// IDs of the original compiled prompts, in their original compiled order.
  /// These also retain the identity of prompts subsequently deleted by edits.
  final List<String> promptIds;

  /// Null selects the shared order, never the first unrelated character.
  final String? characterId;
  final StPresetBindingVersion bindingVersion;

  StPresetSource remapIds(Map<String, String> ids) => StPresetSource(
    document: document,
    promptIds: [for (final id in promptIds) ids[id] ?? id],
    characterId: characterId,
    bindingVersion: bindingVersion,
  );

  @override
  bool operator ==(Object other) =>
      other is StPresetSource &&
      other.document == document &&
      other.characterId == characterId &&
      other.bindingVersion == bindingVersion &&
      other.promptIds.length == promptIds.length &&
      Iterable.generate(promptIds.length).every(
        (index) => other.promptIds[index] == promptIds[index],
      );

  @override
  int get hashCode => Object.hash(
    document,
    characterId,
    bindingVersion,
    Object.hashAll(promptIds),
  );

  @override
  String toString() => 'StPresetSource(<redacted>)';
}

/// Static diagnostics use fixed field names and array positions only. They
/// never contain identifiers, prompt text, URLs or arbitrary external keys.
final class StPresetUnsupported {
  const StPresetUnsupported(this.field, {this.promptIndex, this.orderIndex});

  final String field;
  final int? promptIndex;
  final int? orderIndex;

  @override
  String toString() => 'StPresetUnsupported(<redacted>)';
}
