// 表达会话资源的继承、关闭、有序选择及持久化正文覆盖，永不包含模型凭据。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

enum ChatPresetMode { inherit, none, selected }

final class ChatResourceSelection {
  const ChatResourceSelection.empty()
    : presetMode = ChatPresetMode.inherit,
      presetId = null,
      characterWorldbookId = null,
      worldbookIds = const [],
      followPresetRegex = true,
      regexRuleIds = const [],
      quickPhraseIds = const [],
      bodyOverrides = null,
      hiddenResourceIds = const [];

  ChatResourceSelection({
    this.presetMode = ChatPresetMode.inherit,
    this.presetId,
    this.characterWorldbookId,
    Iterable<String> worldbookIds = const [],
    this.followPresetRegex = true,
    Iterable<String> regexRuleIds = const [],
    Iterable<String> quickPhraseIds = const [],
    this.bodyOverrides,
    Iterable<String> hiddenResourceIds = const [],
  }) : worldbookIds = List.unmodifiable(worldbookIds),
       regexRuleIds = List.unmodifiable(regexRuleIds),
       quickPhraseIds = List.unmodifiable(quickPhraseIds),
       hiddenResourceIds = List.unmodifiable(hiddenResourceIds) {
    if (this.hiddenResourceIds.length > 384 ||
        this.hiddenResourceIds.toSet().length !=
            this.hiddenResourceIds.length ||
        this.hiddenResourceIds.any((id) => !validId(id)) ||
        (bodyOverrides?.quickPhrases.isNotEmpty ?? false) ||
        (bodyOverrides?.defaultWorldbookIds.isNotEmpty ?? false) ||
        (bodyOverrides?.characterWorldbookBindings.isNotEmpty ?? false) ||
        bodyOverrides?.defaultPresetId != null) {
      throw const FormatException('Invalid session resource body overrides');
    }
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
  final bool followPresetRegex;
  bool get usesPresetRegex =>
      followPresetRegex && presetMode != ChatPresetMode.none;

  String? presetRegexPrefix(String? defaultId) {
    final owner = switch (presetMode) {
      ChatPresetMode.inherit => defaultId,
      ChatPresetMode.selected => presetId,
      ChatPresetMode.none => null,
    };
    if (owner == null || hiddenResourceIds.contains(owner)) return null;
    final digest = sha256.convert(utf8.encode(owner));
    return 'preset-regex-$digest-';
  }

  /// 只关联按预设身份导入的规则，按原始序号执行。
  List<String> presetRegexIds(
    ResourceCatalogSnapshot catalog, {
    bool includeHidden = false,
  }) {
    final prefix = presetRegexPrefix(catalog.defaultPresetId);
    if (prefix == null) return const [];
    final found = <({String id, int index})>[];
    for (final rule in catalog.regexRules) {
      if (!rule.canExecute ||
          (!includeHidden && hiddenResourceIds.contains(rule.id)) ||
          rule.scriptType != RegexScriptType.preset ||
          !rule.id.startsWith(prefix)) {
        continue;
      }
      final suffix = rule.id.substring(prefix.length);
      final index = int.tryParse(suffix);
      if (index != null && index >= 0 && index.toString() == suffix) {
        found.add((id: rule.id, index: index));
      }
    }
    found.sort((a, b) => a.index.compareTo(b.index));
    return [for (final item in found) item.id];
  }

  /// 在本会话隐藏或恢复某条资源（用于逐条开关预设配套正则）。
  ChatResourceSelection withHiddenResource(String id, bool hidden) {
    final next = hiddenResourceIds.toList();
    if (hidden) {
      if (!next.contains(id)) next.add(id);
    } else {
      next.remove(id);
    }
    return ChatResourceSelection(
      presetMode: presetMode,
      presetId: presetId,
      characterWorldbookId: characterWorldbookId,
      worldbookIds: worldbookIds,
      followPresetRegex: followPresetRegex,
      regexRuleIds: regexRuleIds,
      quickPhraseIds: quickPhraseIds,
      bodyOverrides: bodyOverrides,
      hiddenResourceIds: next,
    );
  }

  List<String> effectiveRegexIds(ResourceCatalogSnapshot catalog) {
    if (!usesPresetRegex) return regexRuleIds;
    final companions = presetRegexIds(catalog);
    if (companions.isEmpty) return regexRuleIds;
    final scoped = {
      for (final rule in catalog.regexRules)
        if (rule.scriptType == RegexScriptType.scoped) rule.id,
    };
    final manual = regexRuleIds
        .where((id) => !companions.contains(id))
        .toList();
    final firstCard = manual.indexWhere(scoped.contains);
    manual.insertAll(firstCard < 0 ? manual.length : firstCard, companions);
    return manual;
  }

  final List<String> quickPhraseIds;

  /// 会话私有正文随会话存档，覆盖同 kind/id 的共享资源。
  final ResourceCatalogSnapshot? bodyOverrides;

  /// 已在本会话删除的资源不会在重试时静默回退至共享原文。
  final List<String> hiddenResourceIds;

  /// 提示词、预览与显示消费者共用此视图；仅合并读取，不写共享目录。
  ResourceCatalogSnapshot effectiveCatalog(ResourceCatalogSnapshot shared) {
    final overlay = bodyOverrides;
    if (overlay == null && hiddenResourceIds.isEmpty) return shared;
    List<T> merge<T extends CatalogResource>(List<T> base, List<T> own) => [
      for (final item in base)
        if (!hiddenResourceIds.contains(item.id))
          own.where((entry) => entry.id == item.id).firstOrNull ?? item,
      for (final item in own)
        if (!hiddenResourceIds.contains(item.id) &&
            !base.any((entry) => entry.id == item.id))
          item,
    ];
    return shared.copyWith(
      revision: shared.revision > (overlay?.revision ?? 0)
          ? shared.revision
          : (overlay?.revision ?? 0),
      defaultPresetId: () => hiddenResourceIds.contains(shared.defaultPresetId)
          ? null
          : shared.defaultPresetId,
      defaultWorldbookIds: [
        for (final id in shared.defaultWorldbookIds)
          if (!hiddenResourceIds.contains(id)) id,
      ],
      characterWorldbookBindings: {
        for (final entry in shared.characterWorldbookBindings.entries)
          entry.key: CharacterWorldbookBinding(
            primaryId: hiddenResourceIds.contains(entry.value.primaryId)
                ? null
                : entry.value.primaryId,
            additionalIds: [
              for (final id in entry.value.additionalIds)
                if (!hiddenResourceIds.contains(id)) id,
            ],
          ),
      },
      presets: merge(shared.presets, overlay?.presets ?? const []),
      worldbooks: merge(shared.worldbooks, overlay?.worldbooks ?? const []),
      regexRules: merge(shared.regexRules, overlay?.regexRules ?? const []),
    );
  }

  ChatResourceSelection withBodies(
    ResourceCatalogSnapshot value, {
    Iterable<String>? hiddenResourceIds,
  }) => ChatResourceSelection(
    presetMode: presetMode,
    presetId: presetId,
    characterWorldbookId: characterWorldbookId,
    worldbookIds: worldbookIds,
    followPresetRegex: followPresetRegex,
    regexRuleIds: regexRuleIds,
    quickPhraseIds: quickPhraseIds,
    bodyOverrides: value,
    hiddenResourceIds: hiddenResourceIds ?? this.hiddenResourceIds,
  );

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
        followPresetRegex: followPresetRegex,
        regexRuleIds: regexRuleIds,
        quickPhraseIds: quickPhraseIds,
        bodyOverrides: bodyOverrides,
        hiddenResourceIds: hiddenResourceIds,
      );

  ChatResourceSelection withPresetRegex(bool enabled) => ChatResourceSelection(
    presetMode: presetMode,
    presetId: presetId,
    characterWorldbookId: characterWorldbookId,
    worldbookIds: worldbookIds,
    regexRuleIds: regexRuleIds,
    followPresetRegex: enabled,
    quickPhraseIds: quickPhraseIds,
    bodyOverrides: bodyOverrides,
    hiddenResourceIds: hiddenResourceIds,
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
      followPresetRegex: followPresetRegex,
      regexRuleIds: kind == ResourceKind.regex ? ids : regexRuleIds,
      quickPhraseIds: kind == ResourceKind.quickPhrase ? ids : quickPhraseIds,
      bodyOverrides: bodyOverrides,
      hiddenResourceIds: hiddenResourceIds,
    );
  }

  /// Null stops using the character's own worldbook in this conversation.
  ChatResourceSelection withCharacterWorldbook(String? id) =>
      ChatResourceSelection(
        presetMode: presetMode,
        presetId: presetId,
        characterWorldbookId: id,
        worldbookIds: worldbookIds,
        followPresetRegex: followPresetRegex,
        regexRuleIds: regexRuleIds,
        quickPhraseIds: quickPhraseIds,
        bodyOverrides: bodyOverrides,
        hiddenResourceIds: hiddenResourceIds,
      );

  @override
  bool operator ==(Object other) =>
      other is ChatResourceSelection &&
      presetMode == other.presetMode &&
      presetId == other.presetId &&
      characterWorldbookId == other.characterWorldbookId &&
      _same(worldbookIds, other.worldbookIds) &&
      followPresetRegex == other.followPresetRegex &&
      _same(regexRuleIds, other.regexRuleIds) &&
      _same(quickPhraseIds, other.quickPhraseIds) &&
      _sameBodies(bodyOverrides, other.bodyOverrides) &&
      _same(hiddenResourceIds, other.hiddenResourceIds);

  static bool _sameBodies(
    ResourceCatalogSnapshot? a,
    ResourceCatalogSnapshot? b,
  ) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.revision != b.revision) return false;
    for (final kind in [
      ResourceKind.preset,
      ResourceKind.worldbook,
      ResourceKind.regex,
    ]) {
      final first = a.resources(kind);
      final second = b.resources(kind);
      if (first.length != second.length) return false;
      for (var index = 0; index < first.length; index++) {
        if (first[index] != second[index]) return false;
      }
    }
    return true;
  }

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
    followPresetRegex,
    Object.hashAll(regexRuleIds),
    Object.hashAll(quickPhraseIds),
    bodyOverrides?.revision,
    Object.hashAll(bodyOverrides?.presets ?? const []),
    Object.hashAll(bodyOverrides?.worldbooks ?? const []),
    Object.hashAll(bodyOverrides?.regexRules ?? const []),
    Object.hashAll(hiddenResourceIds),
  );
}
