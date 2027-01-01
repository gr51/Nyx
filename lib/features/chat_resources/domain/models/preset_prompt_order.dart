// 以共享提示词引用保存不同所有者的顺序和开关。
final class PresetPromptOrderEntry {
  const PresetPromptOrderEntry({required this.promptId, this.enabled = true});

  final String promptId;
  final bool enabled;

  PresetPromptOrderEntry remapIds(Map<String, String> ids) =>
      PresetPromptOrderEntry(
        promptId: ids[promptId] ?? promptId,
        enabled: enabled,
      );

  @override
  bool operator ==(Object other) =>
      other is PresetPromptOrderEntry &&
      promptId == other.promptId &&
      enabled == other.enabled;

  @override
  int get hashCode => Object.hash(promptId, enabled);
}

final class PresetPromptOrder {
  PresetPromptOrder({
    required this.id,
    this.ownerId,
    required List<PresetPromptOrderEntry> entries,
  }) : entries = List.unmodifiable(entries);

  final String id;

  /// Opaque owner identity. The default order is selected explicitly by ID.
  final String? ownerId;
  final List<PresetPromptOrderEntry> entries;

  PresetPromptOrder copyWith({List<PresetPromptOrderEntry>? entries}) =>
      PresetPromptOrder(
        id: id,
        ownerId: ownerId,
        entries: entries ?? this.entries,
      );

  PresetPromptOrder remapIds(Map<String, String> ids) => PresetPromptOrder(
    id: ids[id] ?? id,
    ownerId: ownerId,
    entries: [for (final entry in entries) entry.remapIds(ids)],
  );

  @override
  bool operator ==(Object other) =>
      other is PresetPromptOrder &&
      id == other.id &&
      ownerId == other.ownerId &&
      entries.length == other.entries.length &&
      Iterable.generate(entries.length)
          .every((i) => entries[i] == other.entries[i]);

  @override
  int get hashCode => Object.hash(id, ownerId, Object.hashAll(entries));
}
