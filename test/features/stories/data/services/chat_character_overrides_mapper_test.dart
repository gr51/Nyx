// 验证角色提示覆盖的独立迁移、显式清空和会话请求作用域。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_character_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('v14 round trips explicit empty and v13 inherits card', () {
    final session = ChatSession.fromSnapshot(storageSnapshot())
      ..characterOverrides = const ChatCharacterOverrides(description: '', scenario: 'New scene');
    final doc = ChatSessionMapper.encode(session.snapshot());
    final current = ChatSessionMapper.decode(utf8.encode(jsonEncode(doc)), fileId: session.id);
    expect(current.characterOverrides, session.characterOverrides);
    expect(current.character.description, session.character.description);
    doc['version'] = 13;
    doc.remove('characterOverrides');
    stripSamplingFields(doc);
    expect(ChatSessionMapper.decode(utf8.encode(jsonEncode(doc)), fileId: session.id).characterOverrides.isEmpty, isTrue);
  });

  test('overrides affect request only and do not rewrite opening or card', () {
    final session = ChatSession.fromSnapshot(storageSnapshot(opening: '{{description}}'));
    final opening = session.openingText;
    session.characterOverrides = const ChatCharacterOverrides(description: '', scenario: 'New scene');
    const history = [ChatMessage(role: ChatMessageRole.user, content: 'question')];
    final text = session.requestFor(history).map((row) => row.content).join('\n');
    expect(text, contains('New scene'));
    expect(text, isNot(contains(session.character.description)));
    expect(session.openingText, opening);
  });
}
