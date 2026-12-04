// 严格读写会话世界书的稀疏扫描覆盖，拒绝未知字段、空值和越界值。
import '../../domain/models/chat_worldbook_settings.dart';

abstract final class ChatWorldbookSettingsMapper {
  static Map<String, Object?> encode(ChatWorldbookSettings value) => {
    if (value.scanDepth != null) 'scanDepth': value.scanDepth,
    if (value.characterBudget != null) 'characterBudget': value.characterBudget,
    if (value.includeNames != null) 'includeNames': value.includeNames,
  };

  static ChatWorldbookSettings read(Object? value) {
    if (value is! Map<String, Object?> ||
        value.keys.any(
          (key) => !const {
            'scanDepth',
            'characterBudget',
            'includeNames',
          }.contains(key),
        ) ||
        (value.containsKey('includeNames') && value['includeNames'] is! bool)) {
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
    );
  }
}
