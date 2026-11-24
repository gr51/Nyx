// 表达会话资源的继承、关闭和有序选择，不复制工坊内容或凭据。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

enum ChatPresetMode { inherit, none, selected }

final class ChatResourceSelection {
  const ChatResourceSelection.empty()
    : presetMode = ChatPresetMode.inherit,
      presetId = null,
      worldbookIds = const [],
      regexRuleIds = const [],
      quickPhraseIds = const [];

  ChatResourceSelection({
    this.presetMode = ChatPresetMode.inherit,
    this.presetId,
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
      ...this.worldbookIds,
      ...this.regexRuleIds,
      ...this.quickPhraseIds,
    ]) {
      if (!validId(id)) throw const FormatException('Invalid resource ID');
    }
  }

  final ChatPresetMode presetMode;
  final String? presetId;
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
      worldbookIds: kind == ResourceKind.worldbook ? ids : worldbookIds,
      regexRuleIds: kind == ResourceKind.regex ? ids : regexRuleIds,
      quickPhraseIds: kind == ResourceKind.quickPhrase ? ids : quickPhraseIds,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatResourceSelection &&
      presetMode == other.presetMode &&
      presetId == other.presetId &&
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
    Object.hashAll(worldbookIds),
    Object.hashAll(regexRuleIds),
    Object.hashAll(quickPhraseIds),
  );
}
