// 严格编解码当前会话作者备注，不改变其他会话字段。
import 'package:nyx/domain/models/prompt_role.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_session_note.dart';

abstract final class ChatSessionNoteMapper {
  static Map<String, Object?> encode(ChatSessionNote note) {
    if (!note.valid) _invalid();
    return {'enabled': note.enabled, 'text': note.text, 'depth': note.depth,
      'role': note.role.name};
  }

  static ChatSessionNote read(Object? value) {
    const keys = {'enabled', 'text', 'depth', 'role'};
    if (value is! Map<String, Object?> || value.length != keys.length ||
        !keys.every(value.containsKey)) {
      _invalid();
    }
    final enabled = value['enabled'];
    final text = value['text'];
    final depth = value['depth'];
    if (enabled is! bool || text is! String || depth is! int) _invalid();
    if (text.length > ChatSessionNote.maxTextLength) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    for (final role in PromptRole.values) {
      if (role.name != value['role']) continue;
      final note = ChatSessionNote(enabled: enabled, text: text, depth: depth, role: role);
      if (!note.valid) _invalid();
      return note;
    }
    _invalid();
  }

  static Never _invalid() => throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
