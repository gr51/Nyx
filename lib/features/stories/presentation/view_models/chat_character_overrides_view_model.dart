// 保存角色提示覆盖编辑草稿，不修改会话或共享角色卡。
import 'package:flutter/foundation.dart';
import '../../domain/models/chat_character_overrides.dart';

enum ChatCharacterField { description, personality, scenario }

final class ChatCharacterOverridesViewModel extends ChangeNotifier {
  ChatCharacterOverridesViewModel(this._value);
  ChatCharacterOverrides _value;
  ChatCharacterOverrides get value => _value;
  String? field(ChatCharacterField field) => switch (field) {
    ChatCharacterField.description => _value.description,
    ChatCharacterField.personality => _value.personality,
    ChatCharacterField.scenario => _value.scenario,
  };
  void setField(ChatCharacterField field, String? text) {
    _value = ChatCharacterOverrides(
      description: field == ChatCharacterField.description ? text : _value.description,
      personality: field == ChatCharacterField.personality ? text : _value.personality,
      scenario: field == ChatCharacterField.scenario ? text : _value.scenario);
    notifyListeners();
  }
}
