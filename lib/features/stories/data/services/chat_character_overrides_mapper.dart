// 严格映射会话角色提示覆盖，保持继承与显式清空的区别。
import '../../domain/models/chat_character_overrides.dart';

abstract final class ChatCharacterOverridesMapper {
  static const _keys = {'description', 'personality', 'scenario'};
  static ChatCharacterOverrides read(Object? value) {
    if (value is! Map<String, Object?> || value.length != _keys.length ||
        !_keys.every(value.containsKey) || value.values.any((v) => v != null && v is! String)) {
      throw const FormatException('Invalid character overrides');
    }
    final result = ChatCharacterOverrides(description: value['description'] as String?,
      personality: value['personality'] as String?, scenario: value['scenario'] as String?);
    if (!result.isValid) throw const FormatException('Invalid character override text');
    return result;
  }
  static Map<String, Object?> encode(ChatCharacterOverrides value) {
    if (!value.isValid) throw const FormatException('Invalid character override text');
    return {'description': value.description, 'personality': value.personality, 'scenario': value.scenario};
  }
}
