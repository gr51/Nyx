// 验证内置编排的回合顺序、状态过滤、角色与人设展开、世界书位置及不可变边界。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_context_builder.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart';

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
  group('applyPromptInjections', _injectionTests);

  group('buildChatContext with a persona', () {
    List<(ChatMessageRole, String)> build(Persona? persona) => _messageValues(
      _context(
        character: const CharacterCard(
          id: 'context-character',
          name: '青禾',
          description: '{{char}}认识{{user}}。',
          tags: [],
          openingMessage: '',
        ),
        opening: '',
        turns: const [],
        pending: _pending,
        persona: persona,
        macros: persona == null
            ? null
            : characterMacros(
                const CharacterCard(
                  id: 'context-character',
                  name: '青禾',
                  description: '',
                  tags: [],
                  openingMessage: '',
                ),
                userName: persona.name,
                persona: persona.description,
              ),
      ),
    );

    test('a persona in the prompt joins the definition under its name', () {
      expect(
        build(
          const Persona(
            id: 'p',
            name: '旅人',
            description: '{{user}}背着旧相机，正在找{{char}}。',
          ),
        ),
        [
          (
            ChatMessageRole.system,
            '$_instruction\n\n角色：青禾\n\n描述：青禾认识旅人。'
                '\n\n用户（旅人）：旅人背着旧相机，正在找青禾。',
          ),
          (ChatMessageRole.user, _pending.userText),
        ],
      );
    });

    test('other placements only lend the name to {{user}}', () {
      const base = [
        (ChatMessageRole.system, '$_instruction\n\n角色：青禾\n\n描述：青禾认识旅人。'),
        (ChatMessageRole.user, '当前的问题'),
      ];
      for (final placement in [
        PersonaPlacement.atDepth,
        PersonaPlacement.none,
      ]) {
        expect(
          build(
            Persona(
              id: 'p',
              name: '旅人',
              description: '背着旧相机。',
              placement: placement,
            ),
          ),
          base,
        );
      }
      // A persona without a description has nothing to add either.
      expect(build(const Persona(id: 'p', name: '旅人')), base);
    });

    test('without a persona the user is called User', () {
      expect(build(null).first, (
        ChatMessageRole.system,
        '$_instruction\n\n角色：青禾\n\n描述：青禾认识User。',
      ));
    });
  });

  group('buildChatContext', () {
    test(
      'orders three complete turns before a pending turn absent from history',
      () {
        final context = _context(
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
        final context = _context(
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
      final context = _context(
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
        final context = _context(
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
          final context = _context(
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
        final context = _context(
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
      final context = _context(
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

    test('a card system prompt replaces the default and can wrap it', () {
      List<ChatMessage> build(String prompt) => _context(
        character: CharacterCard(
          id: 'own-instruction',
          name: '青禾',
          description: '',
          tags: const [],
          openingMessage: '',
          systemPrompt: prompt,
        ),
        opening: '',
        turns: const [],
        pending: _pending,
      );

      expect(build(' 只用{{char}}的口吻回答。 ').first.content, '只用青禾的口吻回答。\n\n角色：青禾');
      expect(
        build('{{original}}\n保持简短。 {{ORIGINAL}}').first.content,
        '$_instruction\n保持简短。 $_instruction\n\n角色：青禾',
      );
      expect(build(' \n').first.content, _system);
    });

    test('places example blocks between the definition and the history', () {
      List<ChatMessage> build(String example) => _context(
        character: CharacterCard(
          id: 'examples',
          name: '青禾',
          description: '',
          tags: const [],
          openingMessage: '',
          messageExample: example,
        ),
        opening: _opening,
        turns: const [_first],
        pending: _pending,
      );

      expect(
        _messageValues(
          build(
            '<START>\n{{user}}: 你好\n{{char}}: 晚上好。\n<start>\n{{char}}: 又见面了。\n',
          ),
        ),
        [
          (ChatMessageRole.system, _system),
          (
            ChatMessageRole.system,
            '[示例对话]\nUser: 你好\n青禾: 晚上好。\n\n[示例对话]\n青禾: 又见面了。',
          ),
          (ChatMessageRole.system, '[开始新的对话]'),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _first.userText),
          (ChatMessageRole.assistant, _first.assistantText),
          (ChatMessageRole.user, _pending.userText),
        ],
      );
      expect(build('{{char}}: 没有分隔符。')[1].content, '[示例对话]\n青禾: 没有分隔符。');
      for (final empty in ['', ' \n', '<START>', '<START>\n \n<START>']) {
        expect(_messageValues(build(empty)), [
          (ChatMessageRole.system, _system),
          (ChatMessageRole.assistant, _opening),
          (ChatMessageRole.user, _first.userText),
          (ChatMessageRole.assistant, _first.assistantText),
          (ChatMessageRole.user, _pending.userText),
        ], reason: empty);
      }
    });

    test('expands card fields with the macros of the conversation', () {
      const character = CharacterCard(
        id: 'macros',
        name: '青禾',
        description: '{{char}}认识{{user}}。{{persona}}',
        personality: '{{scenario}}',
        scenario: '<USER>刚说：{{lastUserMessage}}',
        tags: [],
        openingMessage: '',
        systemPrompt: '{{original}}上一条：{{lastMessage}}',
        messageExample: '{{user}}: 好\n{{char}}: {{lastCharMessage}}',
      );
      final context = _context(
        character: character,
        opening: _opening,
        turns: const [_first],
        pending: _pending,
        macros: characterMacros(character, userName: '旅人', persona: '旅人很安静。'),
      );

      expect(_messageValues(context).take(2), [
        (
          ChatMessageRole.system,
          '$_instruction上一条：${_pending.userText}\n\n角色：青禾\n\n'
              '描述：青禾认识旅人。旅人很安静。\n\n'
              '人格：旅人刚说：${_pending.userText}\n\n'
              '场景：旅人刚说：${_pending.userText}',
        ),
        (ChatMessageRole.system, '[示例对话]\n旅人: 好\n青禾: ${_first.assistantText}'),
      ]);
      // History is sent as written, whatever it looks like.
      expect(
        _context(
          character: character,
          opening: '{{char}}',
          turns: const [],
          pending: const ChatTurn(id: 'raw', userText: '{{user}}'),
        ).skip(3).map((message) => message.content),
        ['{{char}}', '{{user}}'],
      );
    });

    test('matched worldbook text closes the definition', () {
      final context = _context(
        character: _character,
        opening: _opening,
        turns: const [],
        pending: _pending,
        lore: const ['钟楼在北边。', '码头在南边。'],
      );

      expect(_messageValues(context), [
        (ChatMessageRole.system, '$_system\n\n钟楼在北边。\n\n码头在南边。'),
        (ChatMessageRole.assistant, _opening),
        (ChatMessageRole.user, _pending.userText),
      ]);
    });

    test('returns a list that cannot be extended, replaced or shortened', () {
      final context = _context(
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
      final context = _context(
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

void _injectionTests() {
  const system = ChatMessage(role: ChatMessageRole.system, content: '定义');
  const examples = ChatMessage(role: ChatMessageRole.system, content: '示例');
  const opening = ChatMessage(role: ChatMessageRole.assistant, content: '开场');
  const question = ChatMessage(role: ChatMessageRole.user, content: '问题');
  const answer = ChatMessage(role: ChatMessageRole.assistant, content: '回答');
  const prompt = ChatMessage(role: ChatMessageRole.user, content: '当前');
  const messages = [system, examples, opening, question, answer, prompt];

  CharacterCard card({CharacterDepthPrompt? note, String closing = ''}) =>
      CharacterCard(
        id: 'injections',
        name: '青禾',
        description: '',
        tags: const [],
        openingMessage: '',
        depthPrompt: note,
        postHistoryInstructions: closing,
      );

  List<(ChatMessageRole, String)> apply(CharacterCard character) =>
      _messageValues(
        applyPromptInjections(character: character, messages: messages),
      );

  test('returns the same request when the card adds nothing', () {
    expect(
      applyPromptInjections(character: card(), messages: messages),
      same(messages),
    );
    expect(
      applyPromptInjections(
        character: card(
          note: const CharacterDepthPrompt(prompt: ' \n'),
          closing: ' {{original}} ',
        ),
        messages: messages,
      ),
      same(messages),
    );
  });

  test('counts depth from the end of the history, the prompt included', () {
    List<(ChatMessageRole, String)> at(int depth) => apply(
      card(
        note: CharacterDepthPrompt(prompt: ' {{char}}的提示 ', depth: depth),
      ),
    );
    const note = (ChatMessageRole.system, '青禾的提示');
    final base = _messageValues(messages);

    expect(at(0), [...base, note]);
    expect(at(1), [...base.take(5), note, base[5]]);
    expect(at(3), [...base.take(3), note, ...base.skip(3)]);
    // Deeper than the history: above its first message, below definitions.
    expect(at(4), [...base.take(2), note, ...base.skip(2)]);
    expect(at(999), [...base.take(2), note, ...base.skip(2)]);
  });

  test('keeps the note role and ends with post-history instructions', () {
    final result = apply(
      card(
        note: const CharacterDepthPrompt(
          prompt: '提示',
          depth: 0,
          role: PromptRole.assistant,
        ),
        closing: ' {{original}}只写{{char}}的一段话。 ',
      ),
    );
    expect(result.sublist(messages.length), [
      (ChatMessageRole.assistant, '提示'),
      (ChatMessageRole.system, '只写青禾的一段话。'),
    ]);
    expect(
      apply(
        card(
          note: const CharacterDepthPrompt(
            prompt: '提示',
            depth: 1,
            role: PromptRole.user,
          ),
        ),
      )[5],
      (ChatMessageRole.user, '提示'),
    );
  });

  test('expands notes with the conversation macros and its last messages', () {
    final character = card(
      note: const CharacterDepthPrompt(
        prompt: '{{user}}说过：{{lastUserMessage}}',
        depth: 0,
      ),
      closing: '以{{char}}的身份回应{{user}}，接着“{{lastCharMessage}}”。',
    );
    final result = applyPromptInjections(
      character: character,
      messages: messages,
      macros: characterMacros(character, userName: '旅人'),
    );
    final lastUser = messages.lastWhere(
      (message) => message.role == ChatMessageRole.user,
    );
    final lastAssistant = messages.lastWhere(
      (message) => message.role == ChatMessageRole.assistant,
    );
    expect(_messageValues(result).skip(messages.length), [
      (ChatMessageRole.system, '旅人说过：${lastUser.content}'),
      (ChatMessageRole.system, '以青禾的身份回应旅人，接着“${lastAssistant.content}”。'),
    ]);
  });

  test('a persona placed at a depth is inserted before the card note', () {
    const persona = Persona(
      id: 'p',
      name: '旅人',
      description: ' {{user}}背着旧相机。 ',
      placement: PersonaPlacement.atDepth,
      depth: 1,
      role: PromptRole.user,
    );
    final character = card(
      note: const CharacterDepthPrompt(prompt: '角色提示', depth: 1),
    );
    final result = _messageValues(
      applyPromptInjections(
        character: character,
        messages: messages,
        persona: persona,
        macros: characterMacros(character, userName: persona.name),
      ),
    );
    final base = _messageValues(messages);

    expect(result, [
      ...base.take(5),
      (ChatMessageRole.user, '旅人背着旧相机。'),
      (ChatMessageRole.system, '角色提示'),
      base[5],
    ]);
    // On its own, and deeper than the history, it stays below the definitions.
    expect(
      _messageValues(
        applyPromptInjections(
          character: card(),
          messages: messages,
          persona: const Persona(
            id: 'p',
            name: '旅人',
            description: '背着旧相机。',
            placement: PersonaPlacement.atDepth,
            depth: 999,
          ),
        ),
      ),
      [...base.take(2), (ChatMessageRole.system, '背着旧相机。'), ...base.skip(2)],
    );
  });

  test('notes of one role at one depth are sent as one message', () {
    final result = _messageValues(
      applyPromptInjections(
        character: card(
          note: const CharacterDepthPrompt(prompt: '角色提示', depth: 1),
        ),
        messages: messages,
        persona: const Persona(
          id: 'p',
          name: '旅人',
          description: '背着旧相机。',
          placement: PersonaPlacement.atDepth,
          depth: 1,
        ),
      ),
    );
    final base = _messageValues(messages);

    expect(result, [
      ...base.take(5),
      (ChatMessageRole.system, '背着旧相机。\n角色提示'),
      base[5],
    ]);
  });

  test('a persona placed elsewhere adds no note', () {
    for (final persona in [
      const Persona(id: 'p', name: '旅人', description: '背着旧相机。'),
      const Persona(
        id: 'p',
        name: '旅人',
        description: '背着旧相机。',
        placement: PersonaPlacement.none,
      ),
      const Persona(
        id: 'p',
        name: '旅人',
        description: ' ',
        placement: PersonaPlacement.atDepth,
      ),
    ]) {
      expect(
        applyPromptInjections(
          character: card(),
          messages: messages,
          persona: persona,
        ),
        same(messages),
      );
    }
  });

  test('never changes its input and returns an unmodifiable request', () {
    final input = List<ChatMessage>.of(messages);
    final result = applyPromptInjections(
      character: card(closing: '结束'),
      messages: input,
    );
    expect(input, orderedEquals(messages));
    expect(() => result.add(prompt), throwsUnsupportedError);
  });
}

List<ChatMessage> _context({
  required CharacterCard character,
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
  MacroContext? macros,
  Persona? persona,
  List<String> lore = const [],
}) => buildChatContext(
  character: character,
  history: buildChatHistory(opening: opening, turns: turns, pending: pending),
  macros: macros,
  persona: persona,
  lore: lore,
);

List<(ChatMessageRole, String)> _messageValues(List<ChatMessage> messages) =>
    messages.map((message) => (message.role, message.content)).toList();
