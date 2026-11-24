// 验证会话保存开场白原文，并以本会话固定的时间与随机结果展示和发送。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

const _template =
    '{{char}}向{{user}}问好，今天是{{isodate}}，天气{{random::晴::雨::雪::雾}}，点数{{roll::1d1000}}。';

CharacterCard _card({String opening = _template, String closing = ''}) =>
    CharacterCard(
      id: 'card',
      name: '青禾',
      description: '',
      tags: const [],
      openingMessage: opening,
      postHistoryInstructions: closing,
    );

ChatSession _session(String id, {CharacterCard? card}) =>
    ChatSession(card ?? _card(), id: id, now: DateTime.utc(2026, 3, 9, 12));

void main() {
  test('a new session stores the greeting as the card wrote it', () {
    final session = _session('session-1');

    expect(session.opening, _template);
    expect(session.snapshot().opening, _template);
  });

  test('the shown greeting is fixed for the life of the session', () {
    final session = _session('session-1');
    final local = DateTime.utc(2026, 3, 9, 12).toLocal();
    final date =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';

    expect(
      session.openingText,
      matches(RegExp('^青禾向User问好，今天是$date，天气[晴雨雪雾]，点数\\d{1,4}。\$')),
    );
    expect(session.preview, session.openingText);
    // A restored session reads the same text as the one that was saved.
    final restored = ChatSession.fromSnapshot(session.snapshot());
    expect(restored.openingText, session.openingText);
    expect(
      {
        for (var index = 0; index < 24; index++)
          _session('session-$index').openingText,
      }.length,
      greaterThan(1),
    );
  });

  test('requests carry the shown greeting and expanded card notes', () {
    final session = _session(
      'session-1',
      card: _card(
        opening: '{{char}}向{{user}}问好。',
        closing: '以{{char}}回应{{user}}。',
      ),
    );
    const pending = ChatTurn(id: 'turn-1', userText: '你好 {{char}}');

    final messages = session.messagesFor(pending);
    expect(messages.map((message) => (message.role, message.content)).skip(1), [
      (ChatMessageRole.assistant, '青禾向User问好。'),
      (ChatMessageRole.user, '你好 {{char}}'),
    ]);
    expect(session.withCharacterNotes(messages).last.content, '以青禾回应User。');
  });

  test('a greeting stored by an earlier version is shown unchanged', () {
    final restored = ChatSession.fromSnapshot(
      _session('session-1', card: _card(opening: '青禾向你问好。')).snapshot(),
    );

    expect(restored.openingText, '青禾向你问好。');
  });
}
