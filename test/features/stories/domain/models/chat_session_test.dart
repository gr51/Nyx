// 验证会话保存开场白原文，以本会话固定的时间与随机结果展示和发送，并随人设更新称呼。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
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

    final history = session.historyFor(pending);
    expect(history.map((message) => (message.role, message.content)), [
      (ChatMessageRole.assistant, '青禾向User问好。'),
      (ChatMessageRole.user, '你好 {{char}}'),
    ]);
    // Without a preset the standard prompts lay out the request.
    final request = session.requestFor(history);
    expect(request.map((message) => (message.role, message.content)), [
      (ChatMessageRole.system, '扮演 青禾，与 User 对话。只写 青禾 的回复，不要替 User 行动或发言。'),
      (ChatMessageRole.system, '[开始新的对话]'),
      (ChatMessageRole.assistant, '青禾向User问好。'),
      (ChatMessageRole.user, '你好 {{char}}'),
      (ChatMessageRole.system, '以青禾回应User。'),
    ]);
  });

  test('the greeting and request follow the persona in effect', () {
    final session = _session(
      'session-1',
      card: _card(
        opening: '{{char}}向{{user}}问好，点数{{roll::1d1000}}。',
        closing: '{{user}}是谁：{{persona}}',
      ),
    );
    final anonymous = session.openingText;
    expect(anonymous, startsWith('青禾向User问好'));
    expect(session.macros.userName, 'User');

    session.persona = const Persona(
      id: 'traveler',
      name: '旅人',
      description: '背着旧相机。',
    );
    // Only the name changes; the dice the session rolled stay as they were.
    expect(session.openingText, anonymous.replaceFirst('User', '旅人'));
    const pending = ChatTurn(id: 'turn-1', userText: '你好');
    final messages = session.requestFor(session.historyFor(pending));
    expect(messages.first.content, endsWith('不要替 旅人 行动或发言。\n背着旧相机。'));
    expect(messages[2].content, session.openingText);
    expect(messages.last.content, '旅人是谁：背着旧相机。');

    session.persona = null;
    expect(session.openingText, anonymous);
  });

  test('a preset in effect lays out the request instead', () {
    final session = _session(
      'session-1',
      card: _card(opening: '{{char}}向{{user}}问好。', closing: '以{{char}}回应。'),
    );
    const pending = ChatTurn(id: 'turn-1', userText: '你好');
    final history = session.historyFor(pending);

    final request = session.requestFor(
      history,
      preset: newPresetDraft(id: 'preset', name: '预设'),
      lore: ActivatedLore(before: const ['钟楼在北边。']),
    );
    expect(request.map((message) => (message.role, message.content)), [
      (
        ChatMessageRole.system,
        '扮演 青禾，与 User 对话。只写 青禾 的回复，不要替 User 行动或发言。\n钟楼在北边。',
      ),
      (ChatMessageRole.system, '[开始新的对话]'),
      (ChatMessageRole.assistant, '青禾向User问好。'),
      (ChatMessageRole.user, '你好'),
      (ChatMessageRole.system, '以青禾回应。'),
    ]);
  });

  test('a session stores which persona it chose, never the persona', () {
    final session = _session('session-1')
      ..personaId = 'traveler'
      ..persona = const Persona(
        id: 'traveler',
        name: '旅人',
        description: '背着旧相机。',
      );

    final snapshot = session.snapshot();
    expect(snapshot.personaId, 'traveler');
    final restored = ChatSession.fromSnapshot(snapshot);
    expect(restored.personaId, 'traveler');
    // Who that is gets resolved again from the library by the owner.
    expect(restored.persona, isNull);
    expect(_session('session-2').snapshot().personaId, isNull);
  });

  test('a greeting stored by an earlier version is shown unchanged', () {
    final restored = ChatSession.fromSnapshot(
      _session('session-1', card: _card(opening: '青禾向你问好。')).snapshot(),
    );

    expect(restored.openingText, '青禾向你问好。');
  });

  test(
    'selecting an alternate keeps its raw template and expands consistently',
    () {
      final session = _session(
        'session-1',
        card: CharacterCard(
          id: 'card',
          name: '青禾',
          description: '',
          tags: const [],
          openingMessage: '默认 {{char}}',
          alternateGreetings: const ['你好，{{user}}，我是{{char}}。'],
        ),
      )..draft = '保留草稿';

      expect(session.selectOpening(1), isTrue);
      expect(session.opening, '你好，{{user}}，我是{{char}}。');
      expect(session.snapshot().opening, session.opening);
      expect(session.openingText, '你好，User，我是青禾。');
      expect(expandMacros('{{greeting}}', session.macros), session.openingText);
      expect(
        session
            .historyFor(const ChatTurn(id: 'turn-1', userText: '继续'))
            .first
            .content,
        session.openingText,
      );
      expect(session.draft, '保留草稿');
      expect(
        ChatSession.fromSnapshot(session.snapshot()).opening,
        session.opening,
      );
    },
  );

  test(
    'preview and selection share repeatable macros without changing the card',
    () {
      final session = _session(
        'session-1',
        card: CharacterCard(
          id: 'card',
          name: '青禾',
          description: '',
          tags: const [],
          openingMessage: '默认',
          alternateGreetings: const [_template],
        ),
      );
      final preview = session.previewOpening(1);
      expect(session.opening, '默认');
      expect(session.previewOpening(1), preview);
      expect(session.selectOpening(1), isTrue);
      expect(session.openingText, preview);
      expect(ChatSession.fromSnapshot(session.snapshot()).openingText, preview);
      expect(session.character.openingMessage, '默认');
      expect(session.selectOpening(-1), isFalse);
      expect(session.selectOpening(2), isFalse);
      expect(session.openingText, preview);
    },
  );

  test('blank alternatives are selectable and turns lock greeting changes', () {
    final session = _session(
      'session-1',
      card: CharacterCard(
        id: 'card',
        name: '青禾',
        description: '',
        tags: const [],
        openingMessage: '默认',
        alternateGreetings: const [''],
      ),
    );

    expect(session.selectOpening(1), isTrue);
    expect(session.opening, '');
    session.appendTurn(const ChatTurn(id: 'turn-1', userText: '你好'));
    expect(session.selectOpening(0), isFalse);
    expect(session.opening, '');
  });
}
