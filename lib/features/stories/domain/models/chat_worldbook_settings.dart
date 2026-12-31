// 保存当前会话的世界书扫描、预算、递归与分组策略覆盖，并转换为激活选项。
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

final class ChatWorldbookSettings {
  const ChatWorldbookSettings.defaults()
    : scanDepth = null,
      characterBudget = null,
      includeNames = null,
      contextPercentage = null,
      budgetCap = null,
      maxRecursionSteps = null,
      insertionStrategy = null,
      useGroupScoring = null,
      overflowAlert = null;

  factory ChatWorldbookSettings({
    int? scanDepth,
    int? characterBudget,
    bool? includeNames,
    int? contextPercentage,
    int? budgetCap,
    int? maxRecursionSteps,
    String? insertionStrategy,
    bool? useGroupScoring,
    bool? overflowAlert,
  }) {
    if (scanDepth != null && (scanDepth < 0 || scanDepth > maxScanDepth)) {
      throw RangeError.range(scanDepth, 0, maxScanDepth, 'scanDepth');
    }
    if (characterBudget != null &&
        (characterBudget < 0 || characterBudget > maxCharacterBudget)) {
      throw RangeError.range(
        characterBudget,
        0,
        maxCharacterBudget,
        'characterBudget',
      );
    }
    if (contextPercentage != null &&
        (contextPercentage < 0 || contextPercentage > 100)) {
      throw RangeError.range(contextPercentage, 0, 100, 'contextPercentage');
    }
    if (budgetCap != null && (budgetCap < 0 || budgetCap > maxCharacterBudget)) {
      throw RangeError.range(budgetCap, 0, maxCharacterBudget, 'budgetCap');
    }
    if (maxRecursionSteps != null &&
        (maxRecursionSteps < 0 || maxRecursionSteps > maxRecursionLimit)) {
      throw RangeError.range(
        maxRecursionSteps,
        0,
        maxRecursionLimit,
        'maxRecursionSteps',
      );
    }
    if (insertionStrategy != null &&
        !validInsertionStrategies.contains(insertionStrategy)) {
      throw ArgumentError.value(insertionStrategy, 'insertionStrategy');
    }
    return ChatWorldbookSettings._(
      scanDepth,
      characterBudget == activationDefaults.budget ? null : characterBudget,
      includeNames,
      contextPercentage,
      budgetCap,
      maxRecursionSteps,
      insertionStrategy,
      useGroupScoring,
      overflowAlert,
    );
  }

  const ChatWorldbookSettings._(
    this.scanDepth,
    this.characterBudget,
    this.includeNames,
    this.contextPercentage,
    this.budgetCap,
    this.maxRecursionSteps,
    this.insertionStrategy,
    this.useGroupScoring,
    this.overflowAlert,
  );

  // Stored/UI budgets are explicitly UTF-16, including the inherited default.
  static const activationDefaults = WorldbookScanSettings(
    tokenEstimator: worldbookCharacterBudgetCost,
  );
  static const maxScanDepth = WorldbookEntry.maxScanDepth;
  static const maxCharacterBudget = 1000000;
  static const maxRecursionLimit = 100;
  static const defaultContextPercentage = 25;
  static const defaultBudgetCap = 0;
  static const defaultMaxRecursionSteps = 0;
  static const defaultInsertionStrategy = 'evenly';
  static const validInsertionStrategies = {
    'evenly',
    'character_lore_first',
    'global_lore_first',
  };

  final int? scanDepth;
  final int? characterBudget;
  final bool? includeNames;
  final int? contextPercentage;
  final int? budgetCap;
  final int? maxRecursionSteps;
  final String? insertionStrategy;
  final bool? useGroupScoring;
  final bool? overflowAlert;

  /// 会话预算始终按 UTF-16 计量；书级词元预算在激活时独立检查。
  WorldbookScanSettings get effective => WorldbookScanSettings(
    scanDepthOverride: scanDepth,
    includeNames: includeNames ?? true,
    budget: characterBudget ?? activationDefaults.budget,
    tokenEstimator: worldbookCharacterBudgetCost,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatWorldbookSettings &&
      other.scanDepth == scanDepth &&
      other.characterBudget == characterBudget &&
      other.includeNames == includeNames &&
      other.contextPercentage == contextPercentage &&
      other.budgetCap == budgetCap &&
      other.maxRecursionSteps == maxRecursionSteps &&
      other.insertionStrategy == insertionStrategy &&
      other.useGroupScoring == useGroupScoring &&
      other.overflowAlert == overflowAlert;

  @override
  int get hashCode => Object.hash(
    scanDepth,
    characterBudget,
    includeNames,
    contextPercentage,
    budgetCap,
    maxRecursionSteps,
    insertionStrategy,
    useGroupScoring,
    overflowAlert,
  );
}
