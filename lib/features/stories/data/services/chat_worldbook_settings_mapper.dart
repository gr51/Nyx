// 严格读写会话世界书的稀疏扫描覆盖，拒绝未知字段、空值和越界值。
import '../../domain/models/chat_worldbook_settings.dart';

abstract final class ChatWorldbookSettingsMapper {
  static const allowedFields = {
    'scanDepth',
    'characterBudget',
    'includeNames',
    'contextPercentage',
    'budgetCap',
    'maxRecursionSteps',
    'insertionStrategy',
    'useGroupScoring',
    'overflowAlert',
  };

  static Map<String, Object?> encode(ChatWorldbookSettings value) => {
    if (value.scanDepth != null) 'scanDepth': value.scanDepth,
    if (value.characterBudget != null) 'characterBudget': value.characterBudget,
    if (value.includeNames != null) 'includeNames': value.includeNames,
    if (value.contextPercentage != null)
      'contextPercentage': value.contextPercentage,
    if (value.budgetCap != null) 'budgetCap': value.budgetCap,
    if (value.maxRecursionSteps != null)
      'maxRecursionSteps': value.maxRecursionSteps,
    if (value.insertionStrategy != null)
      'insertionStrategy': value.insertionStrategy,
    if (value.useGroupScoring != null) 'useGroupScoring': value.useGroupScoring,
    if (value.overflowAlert != null) 'overflowAlert': value.overflowAlert,
  };

  static ChatWorldbookSettings read(Object? value) {
    if (value is! Map<String, Object?> ||
        value.keys.any((key) => !allowedFields.contains(key)) ||
        (value.containsKey('includeNames') && value['includeNames'] is! bool) ||
        (value.containsKey('useGroupScoring') &&
            value['useGroupScoring'] is! bool) ||
        (value.containsKey('overflowAlert') &&
            value['overflowAlert'] is! bool) ||
        (value.containsKey('insertionStrategy') &&
            (value['insertionStrategy'] is! String ||
                !ChatWorldbookSettings.validInsertionStrategies.contains(
                  value['insertionStrategy'],
                )))) {
      throw const FormatException('Invalid worldbook settings');
    }
    int? number(String key, int max) {
      if (!value.containsKey(key)) return null;
      final parsed = value[key];
      if (parsed is! int || parsed < 0 || parsed > max) {
        throw const FormatException('Invalid worldbook setting range');
      }
      return parsed;
    }

    return ChatWorldbookSettings(
      scanDepth: number('scanDepth', ChatWorldbookSettings.maxScanDepth),
      characterBudget: number(
        'characterBudget',
        ChatWorldbookSettings.maxCharacterBudget,
      ),
      includeNames: value['includeNames'] as bool?,
      contextPercentage: number('contextPercentage', 100),
      budgetCap: number('budgetCap', ChatWorldbookSettings.maxCharacterBudget),
      maxRecursionSteps: number(
        'maxRecursionSteps',
        ChatWorldbookSettings.maxRecursionLimit,
      ),
      insertionStrategy: value['insertionStrategy'] as String?,
      useGroupScoring: value['useGroupScoring'] as bool?,
      overflowAlert: value['overflowAlert'] as bool?,
    );
  }
}
