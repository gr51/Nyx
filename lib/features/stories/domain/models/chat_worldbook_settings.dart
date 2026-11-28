// 保存当前会话的世界书扫描覆盖，校验整数边界并转换为既有激活选项。
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

final class ChatWorldbookSettings {
  const ChatWorldbookSettings.defaults()
    : scanDepth = null,
      characterBudget = null;

  factory ChatWorldbookSettings({int? scanDepth, int? characterBudget}) {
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
      scanDepth == activationDefaults.scanDepth ? null : scanDepth,
      characterBudget == activationDefaults.budget ? null : characterBudget,
    );
  }

  const ChatWorldbookSettings._(this.scanDepth, this.characterBudget);

  // Stored/UI budgets are explicitly UTF-16, including the inherited default.
  static const activationDefaults = WorldbookScanSettings(
    tokenEstimator: worldbookCharacterBudgetCost,
  );
  static const maxScanDepth = WorldbookEntry.maxScanDepth;
  static const maxCharacterBudget = 1000000;

  final int? scanDepth;
  final int? characterBudget;

  WorldbookScanSettings get effective => WorldbookScanSettings(
    scanDepth: scanDepth ?? activationDefaults.scanDepth,
    budget: characterBudget ?? activationDefaults.budget,
    tokenEstimator: worldbookCharacterBudgetCost,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatWorldbookSettings &&
      other.scanDepth == scanDepth &&
      other.characterBudget == characterBudget;

  @override
  int get hashCode => Object.hash(scanDepth, characterBudget);
}
