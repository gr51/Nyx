// 验证会话备注在组合字段中往返、旧记录默认关闭及请求位置。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_note.dart';
import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('v12 defaults disabled; current schema preserves all fields', () {
    final session = ChatSession.fromSnapshot(messageEditSnapshot())
      ..customTitle = 'named'
      ..openingVisibility = ChatMessageVisibility.hidden
      ..sessionNote = const ChatSessionNote(enabled: true, text: 'director', depth: 0);
    final encoded = ChatSessionMapper.encode(session.snapshot());
    final restored = ChatSessionMapper.decode(utf8.encode(jsonEncode(encoded)), fileId: session.id);
    expect(restored.sessionNote, session.sessionNote);
    expect(restored.customTitle, 'named');
    expect(restored.openingVisibility, ChatMessageVisibility.hidden);
    expect(restored.turns.single.resourcePins, session.turns.single.resourcePins);
    restoreLegacyTurnFields(encoded);
    encoded['version'] = 12;
    encoded.remove('sessionNote');
    encoded.remove('characterOverrides');
    encoded.remove('samplingOverrides');
    for (final turn in encoded['turns'] as List) { (turn as Map).remove('sampling'); }
    expect(ChatSessionMapper.decode(utf8.encode(jsonEncode(encoded)),
        fileId: session.id).sessionNote, const ChatSessionNote());
  });

  test('note is expanded and injected once after user at depth zero', () {
    final session = ChatSession.fromSnapshot(messageEditSnapshot())
      ..sessionNote = const ChatSessionNote(enabled: true, text: 'Guide {{char}}',
          depth: 0, role: PromptRole.user);
    const history = [ChatMessage(role: ChatMessageRole.user, content: 'question')];
    final request = session.requestFor(history);
    expect(request.where((message) => message.content.contains('Guide Synthetic')), hasLength(1));
    expect(request.indexWhere((message) => message.content == 'Guide Synthetic'),
        greaterThan(request.indexWhere((message) => message.content == 'question')));
    session.sessionNote = const ChatSessionNote(text: 'disabled');
    expect(session.requestFor(history).any((message) => message.content.contains('disabled')), isFalse);
  });
}
