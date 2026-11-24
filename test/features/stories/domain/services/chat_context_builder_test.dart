// 验证聊天上下文的回合顺序、状态过滤、角色展开与不可变边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_context_builder.dart';

const _character = CharacterCard(
  id: 'context-character',
  name: '青禾',
  description: '',
  tags: [],
  openingMessage: '角色卡中的开场不应覆盖会话开场。',
);
const _instruction = '请扮演以下角色，与用户进行对话。不要替用户决定行动或编写用户的回复。';
const _system = '$_instruction\n\n角色：青禾';
const _opening = '晚上好，我们开始吧。';
const _first = ChatTurn(
  id: 'first',
  userText: '第一个问题',
  assistantText: '第一个回答',
  status: ChatTurnStatus.complete,
);
const _second = ChatTurn(
  id: 'second',
  userText: '第二个问题',
  assistantText: '第二个回答',
  status: ChatTurnStatus.complete,
);
const _third = ChatTurn(
  id: 'third',
  userText: '第三个问题',
  assistantText: '第三个回答',
  status: ChatTurnStatus.complete,
);
const _pending = ChatTurn(
  id: 'pending',
  userText: '当前的问题',
  assistantText: '当前尚未完成的回复',
  status: ChatTurnStatus.generating,
);

void main() {
  group('buildChatContext', () {
    test(
      'orders three complete turns before a pending turn absent from history',
      () {
        final context = buildChatContext(
          character: _character,
          opening: _opening,
          turns: const [_first, _second, _third],
          pending: _pending,
        );

        expect(_messageValues(context), [
          (ChatMessageRole.system, _system),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _first.userText),
          (ChatMessageRole.assistant, _first.assistantText),
          (ChatMessageRole.user, _second.userText),
          (ChatMessageRole.assistant, _second.assistantText),
          (ChatMessageRole.user, _third.userText),
          (ChatMessageRole.assistant, _third.assistantText),
          (ChatMessageRole.user, _pending.userText),
        ]);
      },
    );

    test(
      'excludes both messages of every incomplete turn in mixed history',
      () {
        final context = buildChatContext(
          character: _character,
          opening: _opening,
          turns: const [
            ChatTurn(
              id: 'failed',
              userText: '失败的问题',
              assistantText: '失败前的部分回复',
              status: ChatTurnStatus.failed,
            ),
            _first,
            ChatTurn(
              id: 'stopped',
              userText: '停止的问题',
              assistantText: '停止前的部分回复',
              status: ChatTurnStatus.stopped,
            ),
            _second,
            ChatTurn(
              id: 'truncated',
              userText: '截断的问题',
              assistantText: '截断的部分回复',
              status: ChatTurnStatus.truncated,
            ),
            ChatTurn(
              id: 'generating',
              userText: '仍在生成的问题',
              assistantText: '仍在生成的部分回复',
              status: ChatTurnStatus.generating,
            ),
            _third,
          ],
          pending: _pending,
        );

        expect(_messageValues(context), [
          (ChatMessageRole.system, _system),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _first.userText),
          (ChatMessageRole.assistant, _first.assistantText),
          (ChatMessageRole.user, _second.userText),
          (ChatMessageRole.assistant, _second.assistantText),
          (ChatMessageRole.user, _third.userText),
          (ChatMessageRole.assistant, _third.assistantText),
          (ChatMessageRole.user, _pending.userText),
        ]);
      },
    );

    test('includes pending only once at the end and excludes later turns', () {
      final context = buildChatContext(
        character: _character,
        opening: _opening,
        turns: const [_first, _pending, _second, _third],
        pending: _pending,
      );

      expect(_messageValues(context), [
        (ChatMessageRole.system, _system),
        (ChatMessageRole.assistant, _opening),
        (ChatMessageRole.user, _first.userText),
        (ChatMessageRole.assistant, _first.assistantText),
        (ChatMessageRole.user, _pending.userText),
      ]);
    });

    test(
      'stops at the first matching pending id rather than object identity',
      () {
        final previousPending = ChatTurn(
          id: _pending.id,
          userText: '重试前的问题',
          assistantText: '重试前的旧回复',
          status: ChatTurnStatus.complete,
        );
        final context = buildChatContext(
          character: _character,
          opening: _opening,
          turns: [_first, previousPending, _second, _pending, _third],
          pending: _pending,
        );

        expect(_messageValues(context), [
          (ChatMessageRole.system, _system),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _first.userText),
          (ChatMessageRole.assistant, _first.assistantText),
          (ChatMessageRole.user, _pending.userText),
        ]);
      },
    );

    for (final opening in ['', ' \n\t ']) {
      final label = opening.isEmpty ? 'empty' : 'whitespace-only';
      test(
        'omits a $label opening without falling back to the character card',
        () {
          final context = buildChatContext(
            character: _character,
            opening: opening,
            turns: const [],
            pending: _pending,
          );

          expect(_messageValues(context), [
            (ChatMessageRole.system, _system),
            (ChatMessageRole.user, _pending.userText),
          ]);
        },
      );
    }

    for (final value in ['', ' \n\t ']) {
      final label = value.isEmpty ? 'empty' : 'whitespace-only';
      test('omits $label description, personality and scenario fields', () {
        final character = CharacterCard(
          id: 'empty-fields',
          name: _character.name,
          description: value,
          personality: value,
          scenario: value,
          tags: const [],
          openingMessage: '',
        );
        final context = buildChatContext(
          character: character,
          opening: _opening,
          turns: const [],
          pending: _pending,
        );

        expect(_messageValues(context), [
          (ChatMessageRole.system, _system),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _pending.userText),
        ]);
      });
    }

    test('expands every char placeholder in all three character fields', () {
      const character = CharacterCard(
        id: 'expanded-fields',
        name: '青禾',
        description: '{{char}}记得{{char}}的名字。',
        personality: '{{char}}谨慎，{{char}}诚实。',
        scenario: '{{char}}在车站等候{{char}}的同伴。',
        tags: [],
        openingMessage: '',
      );
      final context = buildChatContext(
        character: character,
        opening: _opening,
        turns: const [],
        pending: _pending,
      );

      expect(_messageValues(context), [
        (
          ChatMessageRole.system,
          '$_system\n\n'
              '描述：青禾记得青禾的名字。\n\n'
              '人格：青禾谨慎，青禾诚实。\n\n'
              '场景：青禾在车站等候青禾的同伴。',
        ),
        (ChatMessageRole.assistant, _opening),
        (ChatMessageRole.user, _pending.userText),
      ]);
    });

    test('returns a list that cannot be extended, replaced or shortened', () {
      final context = buildChatContext(
        character: _character,
        opening: _opening,
        turns: const [_first],
        pending: _pending,
      );
      final before = _messageValues(context);
      const replacement = ChatMessage(
        role: ChatMessageRole.user,
        content: '不应写入上下文',
      );

      expect(() => context.add(replacement), throwsUnsupportedError);
      expect(() => context.insert(0, replacement), throwsUnsupportedError);
      expect(() => context[0] = replacement, throwsUnsupportedError);
      expect(() => context.removeAt(0), throwsUnsupportedError);
      expect(() => context.length = 0, throwsUnsupportedError);
      expect(context.clear, throwsUnsupportedError);
      expect(_messageValues(context), before);
    });

    test('preserves the input history and returns an independent snapshot', () {
      final turns = [
        _third,
        _first,
        const ChatTurn(
          id: 'failed',
          userText: '输入中保留的失败问题',
          assistantText: '输入中保留的部分回复',
          status: ChatTurnStatus.failed,
        ),
        _pending,
        _second,
      ];
      final before = List<ChatTurn>.of(turns);
      final context = buildChatContext(
        character: _character,
        opening: _opening,
        turns: turns,
        pending: _pending,
      );

      expect(turns, orderedEquals(before));
      expect(_messageValues(context), [
        (ChatMessageRole.system, _system),
        (ChatMessageRole.assistant, _opening),
        (ChatMessageRole.user, _third.userText),
        (ChatMessageRole.assistant, _third.assistantText),
        (ChatMessageRole.user, _first.userText),
        (ChatMessageRole.assistant, _first.assistantText),
        (ChatMessageRole.user, _pending.userText),
      ]);

      final snapshot = _messageValues(context);
      turns.clear();
      expect(_messageValues(context), snapshot);
    });
  });
}

List<(ChatMessageRole, String)> _messageValues(List<ChatMessage> messages) =>
    messages.map((message) => (message.role, message.content)).toList();
