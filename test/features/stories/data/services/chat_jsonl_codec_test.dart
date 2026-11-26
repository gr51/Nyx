// 验证 JSONL 替代回复的选择映射、有界窗口及非法变体回退。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('invalid swipe metadata falls back to mes without restoring unknown content', () {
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
    expect(encoded, contains('"swipes":["edited"]'));
    expect(encoded, isNot(contains('old reply')));
  });
  test('valid swipes override mes and preserve selection through export', () {
    final rows = [
      {'user_name': 'User', 'character_name': 'Card', 'chat_metadata': {}},
      {'is_user': true, 'mes': 'question'},
      {'is_user': false, 'mes': '', 'swipes': ['first', 'second'], 'swipe_id': 1},
    ];
    final snapshot = ChatJsonlCodec.decode(utf8.encode(rows.map(jsonEncode).join('\n')),
      character: storageCharacter(), now: DateTime.utc(2026));
    expect(snapshot.turns.single.selectedReply, 1);
    expect(snapshot.turns.single.assistantText, 'second');
    final roundTrip = ChatJsonlCodec.decode(ChatJsonlCodec.encode(snapshot, userName: 'User'),
      character: storageCharacter(), now: DateTime.utc(2026));
    expect(roundTrip.turns.single.replies.map((reply) => reply.text), ['first', 'second']);
    expect(roundTrip.turns.single.selectedReply, 1);
  });

  test('oversized swipe list retains a window containing the selection', () {
    final rows = [
      {'user_name': 'User', 'character_name': 'Card', 'chat_metadata': {}},
      {'is_user': true, 'mes': 'question'},
      {'is_user': false, 'mes': 'fallback',
        'swipes': List.generate(40, (index) => 'reply-$index'), 'swipe_id': 35},
    ];
    final snapshot = ChatJsonlCodec.decode(utf8.encode(rows.map(jsonEncode).join('\n')),
      character: storageCharacter(), now: DateTime.utc(2026));
    expect(snapshot.turns.single.replies, hasLength(ChatTurn.maxReplies));
    expect(snapshot.turns.single.assistantText, 'reply-35');
    expect(snapshot.turns.single.replies.first.text, 'reply-20');
  });

  for (final fields in <Map<String, Object?>>[
    {'swipes': ['first'], 'swipe_id': -1},
    {'swipes': ['first'], 'swipe_id': 1},
    {'swipes': ['first'], 'swipe_id': 0.0},
    {'swipes': [], 'swipe_id': 0},
    {'swipes': ['first', 7], 'swipe_id': 0},
    {'swipes': ['first', ' '], 'swipe_id': 0},
    {'swipes': 'first', 'swipe_id': 0},
  ]) {
    test('invalid swipes fall back to mes: $fields', () {
      final rows = [
        {'user_name': 'User', 'character_name': 'Card', 'chat_metadata': {}},
        {'is_user': true, 'mes': 'question'},
        {'is_user': false, 'mes': 'fallback', ...fields},
      ];
      final snapshot = ChatJsonlCodec.decode(utf8.encode(rows.map(jsonEncode).join('\n')),
        character: storageCharacter(), now: DateTime.utc(2026));
      expect(snapshot.turns.single.replies, hasLength(1));
      expect(snapshot.turns.single.assistantText, 'fallback');
    });
  }

  test('export filters incomplete variants and remaps selected source index', () {
    final source = storageSnapshot(opening: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 3, replies: [
        ChatReply(status: ChatTurnStatus.stopped),
        ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'partial', status: ChatTurnStatus.stopped),
        ChatReply(text: 'second', status: ChatTurnStatus.complete),
      ]),
    ]);
    final rows = utf8.decode(ChatJsonlCodec.encode(source, userName: 'User')).trim().split('\n');
    final reply = jsonDecode(rows.last) as Map;
    expect(reply['swipes'], ['first', 'second']);
    expect(reply['swipe_id'], 1);
    expect(reply['mes'], 'second');
  });

  test('export chooses an available complete reply when selection is incomplete', () {
    final source = storageSnapshot(opening: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 1, replies: [
        ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'partial', status: ChatTurnStatus.stopped),
        ChatReply(text: 'last', status: ChatTurnStatus.complete),
      ]),
    ]);
    final rows = utf8.decode(ChatJsonlCodec.encode(source, userName: 'User')).trim().split('\n');
    final reply = jsonDecode(rows.last) as Map;
    expect(reply['swipes'], ['first', 'last']);
    expect(reply['swipe_id'], 1);
    expect(reply['mes'], 'last');
  });

  test('an oversized unselected swipe uses the size failure classification', () {
    final rows = [
      {'user_name': 'User', 'character_name': 'Card', 'chat_metadata': {}},
      {'is_user': true, 'mes': 'question'},
      {'is_user': false, 'mes': 'selected', 'swipe_id': 0,
        'swipes': ['selected', 'x' * (512 * 1024 + 1)]},
    ];
    expect(() => ChatJsonlCodec.decode(utf8.encode(rows.map(jsonEncode).join('\n')),
      character: storageCharacter(), now: DateTime.utc(2026)),
      throwsA(isA<ChatTransferFailure>().having((failure) => failure.issue,
        'issue', ChatTransferIssue.tooLarge)));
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
