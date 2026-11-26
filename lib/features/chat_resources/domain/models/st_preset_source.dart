// 保存预设的有界原始文档与编译身份，不在领域层解析或解释外部 JSON。
final class StPresetSource {
  StPresetSource({
    required this.document,
    required List<String> promptIds,
    this.characterId,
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

  StPresetSource remapIds(Map<String, String> ids) => StPresetSource(
    document: document,
    promptIds: [for (final id in promptIds) ids[id] ?? id],
    characterId: characterId,
  );

  @override
  bool operator ==(Object other) =>
      other is StPresetSource &&
      other.document == document &&
      other.characterId == characterId &&
      other.promptIds.length == promptIds.length &&
      Iterable.generate(promptIds.length).every(
        (index) => other.promptIds[index] == promptIds[index],
      );

  @override
  int get hashCode => Object.hash(
    document,
    characterId,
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
