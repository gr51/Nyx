// 保存当前会话的世界书扫描深度、字符预算和说话人名称覆盖，并转换为激活选项。
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

final class ChatWorldbookSettings {
  const ChatWorldbookSettings.defaults()
    : scanDepth = null,
      characterBudget = null,
      includeNames = null;

  factory ChatWorldbookSettings({
    int? scanDepth,
    int? characterBudget,
    bool? includeNames,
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
    return ChatWorldbookSettings._(
      scanDepth,
      characterBudget == activationDefaults.budget ? null : characterBudget,
      includeNames,
    );
  }

  const ChatWorldbookSettings._(
    this.scanDepth,
    this.characterBudget,
    this.includeNames,
  );

  // Stored/UI budgets are explicitly UTF-16, including the inherited default.
  static const activationDefaults = WorldbookScanSettings(
    tokenEstimator: worldbookCharacterBudgetCost,
  );
  static const maxScanDepth = WorldbookEntry.maxScanDepth;
  static const maxCharacterBudget = 1000000;

  final int? scanDepth;
  final int? characterBudget;
  final bool? includeNames;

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
      other.includeNames == includeNames;

  @override
  int get hashCode => Object.hash(scanDepth, characterBudget, includeNames);
}
