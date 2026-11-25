// 表达会话资源的继承、关闭和有序选择，不复制工坊内容或凭据。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

enum ChatPresetMode { inherit, none, selected }

final class ChatResourceSelection {
  const ChatResourceSelection.empty()
    : presetMode = ChatPresetMode.inherit,
      presetId = null,
      characterWorldbookId = null,
      worldbookIds = const [],
      regexRuleIds = const [],
      quickPhraseIds = const [];

  ChatResourceSelection({
    this.presetMode = ChatPresetMode.inherit,
    this.presetId,
    this.characterWorldbookId,
    Iterable<String> worldbookIds = const [],
    Iterable<String> regexRuleIds = const [],
    Iterable<String> quickPhraseIds = const [],
  }) : worldbookIds = List.unmodifiable(worldbookIds),
       regexRuleIds = List.unmodifiable(regexRuleIds),
       quickPhraseIds = List.unmodifiable(quickPhraseIds) {
    if ((presetMode == ChatPresetMode.selected) != (presetId != null)) {
      throw const FormatException('Invalid preset selection');
    }
    for (final ids in [
      this.worldbookIds,
      this.regexRuleIds,
      this.quickPhraseIds,
    ]) {
      if (ids.length > 32 || ids.toSet().length != ids.length) {
        throw const FormatException('Invalid resource selection');
      }
    }
    for (final id in [
      ?presetId,
      ?characterWorldbookId,
      ...this.worldbookIds,
      ...this.regexRuleIds,
      ...this.quickPhraseIds,
    ]) {
      if (!validId(id)) throw const FormatException('Invalid resource ID');
    }
  }

  final ChatPresetMode presetMode;
  final String? presetId;

  /// The worldbook that came with the character's card, in use for as long
  /// as the catalog has it. Unlike [worldbookIds] it is no promise that the
  /// book exists: a card may bring none, and the book may be deleted.
  final String? characterWorldbookId;
  final List<String> worldbookIds;
  final List<String> regexRuleIds;
  final List<String> quickPhraseIds;

  static bool validId(String id) =>
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$').stringMatch(id) == id;

  List<String> idsFor(ResourceKind kind) => switch (kind) {
    ResourceKind.preset => presetId == null ? const [] : [presetId!],
    ResourceKind.worldbook => worldbookIds,
    ResourceKind.regex => regexRuleIds,
    ResourceKind.quickPhrase => quickPhraseIds,
  };

  ChatResourceSelection withPreset(ChatPresetMode mode, [String? id]) =>
      ChatResourceSelection(
        presetMode: mode,
        presetId: mode == ChatPresetMode.selected ? id : null,
        characterWorldbookId: characterWorldbookId,
        worldbookIds: worldbookIds,
        regexRuleIds: regexRuleIds,
        quickPhraseIds: quickPhraseIds,
      );

  ChatResourceSelection withIds(ResourceKind kind, Iterable<String> ids) {
    if (kind == ResourceKind.preset) {
      throw const FormatException('Use preset selection mode');
    }
    return ChatResourceSelection(
      presetMode: presetMode,
      presetId: presetId,
      characterWorldbookId: characterWorldbookId,
      worldbookIds: kind == ResourceKind.worldbook ? ids : worldbookIds,
      regexRuleIds: kind == ResourceKind.regex ? ids : regexRuleIds,
      quickPhraseIds: kind == ResourceKind.quickPhrase ? ids : quickPhraseIds,
    );
  }

  /// Null stops using the character's own worldbook in this conversation.
  ChatResourceSelection withCharacterWorldbook(String? id) =>
      ChatResourceSelection(
        presetMode: presetMode,
        presetId: presetId,
        characterWorldbookId: id,
        worldbookIds: worldbookIds,
        regexRuleIds: regexRuleIds,
        quickPhraseIds: quickPhraseIds,
      );

  @override
  bool operator ==(Object other) =>
      other is ChatResourceSelection &&
      presetMode == other.presetMode &&
      presetId == other.presetId &&
      characterWorldbookId == other.characterWorldbookId &&
      _same(worldbookIds, other.worldbookIds) &&
      _same(regexRuleIds, other.regexRuleIds) &&
      _same(quickPhraseIds, other.quickPhraseIds);

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    presetMode,
    presetId,
    characterWorldbookId,
    Object.hashAll(worldbookIds),
    Object.hashAll(regexRuleIds),
    Object.hashAll(quickPhraseIds),
  );
}
