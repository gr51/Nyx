// 验证 JSONL 只输出当前完整可见问答且未知旧正文不会回填。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('import edit export never restores swipes or unknown content', () {
    final rows = [
      {'user_name': 'User', 'character_name': 'Card', 'chat_metadata': {'oldText': 'secret-old'}},
      {'is_user': true, 'mes': 'question'},
      {'is_user': false, 'mes': 'old reply', 'swipes': ['secret-old'], 'extra': {'oldText': 'secret-old'}},
    ];
    final snapshot = ChatJsonlCodec.decode(utf8.encode(rows.map(jsonEncode).join('\n')),
      character: storageCharacter(), now: DateTime.utc(2026));
    final session = ChatSession.fromSnapshot(snapshot);
    session.turns[0] = session.turns[0].withText(assistantText: 'edited');
    final encoded = utf8.decode(ChatJsonlCodec.encode(session.snapshot(), userName: 'User'));
    expect(encoded, contains('edited'));
    expect(encoded, isNot(contains('secret-old')));
    expect(encoded, isNot(contains('swipes')));
    expect(encoded, isNot(contains('old reply')));
  });
  test('hidden deleted and single sides excluded; folded complete pair kept', () {
    final session = ChatSession.fromSnapshot(storageSnapshot());
    session.openingVisibility = ChatMessageVisibility.deleted;
    session.opening = '';
    session.turns.clear();
    session.turns.addAll([
      const ChatTurn(id: 'turn-hidden', userText: 'hidden-user', assistantText: 'hidden-reply',
        status: ChatTurnStatus.complete, userVisibility: ChatMessageVisibility.hidden),
      const ChatTurn(id: 'turn-deleted', userText: 'single-side', assistantText: '',
        status: ChatTurnStatus.complete, assistantVisibility: ChatMessageVisibility.deleted),
      const ChatTurn(id: 'turn-kept', userText: 'folded-user', assistantText: 'current-reply',
        status: ChatTurnStatus.complete, userVisibility: ChatMessageVisibility.folded),
    ]);
    final output = utf8.decode(ChatJsonlCodec.encode(session.snapshot(), userName: 'User'));
    expect(output, contains('folded-user'));
    expect(output, isNot(contains('hidden-user')));
    expect(output, isNot(contains('single-side')));
    final imported = ChatJsonlCodec.decode(utf8.encode(output), character: storageCharacter(), now: DateTime.utc(2026));
    expect(imported.turns, hasLength(1));
    expect(imported.turns.single.assistantText, 'current-reply');
  });
}
