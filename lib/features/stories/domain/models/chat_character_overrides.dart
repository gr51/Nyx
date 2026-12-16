// 保存会话独有的角色提示覆盖，null 继承冻结卡片，空字符串显式清空。
import 'chat_message_part.dart';

final class ChatCharacterOverrides {
  const ChatCharacterOverrides({this.description, this.personality, this.scenario});
  final String? description;
  final String? personality;
  final String? scenario;
  bool get isEmpty => description == null && personality == null && scenario == null;
  bool get isValid => _accepts(description) && _accepts(personality) && _accepts(scenario);
  static bool _accepts(String? value) => value == null ||
      !value.contains('\u0000') && value.length <= ChatMessageLimits.opening;
  @override
  bool operator ==(Object other) => other is ChatCharacterOverrides &&
      description == other.description && personality == other.personality && scenario == other.scenario;
  @override
  int get hashCode => Object.hash(description, personality, scenario);
}
