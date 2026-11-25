// 验证请求零件：对话历史的取舍、预设之外的深度提示、按深度与次序插入，以及角色卡指令对原文的替换。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart';

const _history = [
  ChatMessage(role: ChatMessageRole.user, content: '一'),
  ChatMessage(role: ChatMessageRole.assistant, content: '二'),
  ChatMessage(role: ChatMessageRole.user, content: '三'),
];

DepthNote _note(
  String text, {
  required int depth,
  int order = defaultNoteOrder,
  PromptRole role = PromptRole.system,
}) => (depth: depth, order: order, role: role, text: text);

List<(ChatMessageRole, String)> _values(List<ChatMessage> messages) =>
    messages.map((message) => (message.role, message.content)).toList();

ChatTurn _turn(String id, {ChatTurnStatus status = ChatTurnStatus.complete}) =>
    ChatTurn(id: id, userText: '$id 问', assistantText: '$id 答', status: status);

CharacterCard _card({CharacterDepthPrompt? note}) => CharacterCard(
  id: 'card',
  name: '青禾',
  description: '',
  tags: const [],
  openingMessage: '',
  depthPrompt: note,
);

void main() {
  group('buildChatHistory', () {
    const pending = ChatTurn(id: 'now', userText: '现在问');

    test('greeting, completed turns in order, then the prompt', () {
      expect(
        _values(
          buildChatHistory(
            opening: '开场',
            turns: [_turn('一'), _turn('二')],
            pending: pending,
          ),
        ),
        const [
          (ChatMessageRole.assistant, '开场'),
          (ChatMessageRole.user, '一 问'),
          (ChatMessageRole.assistant, '一 答'),
          (ChatMessageRole.user, '二 问'),
          (ChatMessageRole.assistant, '二 答'),
          (ChatMessageRole.user, '现在问'),
        ],
      );
    });

    test('a turn that did not complete leaves out both of its messages', () {
      expect(
        _values(
          buildChatHistory(
            opening: '开场',
            turns: [
              _turn('失败', status: ChatTurnStatus.failed),
              _turn('一'),
              _turn('停止', status: ChatTurnStatus.stopped),
              _turn('截断', status: ChatTurnStatus.truncated),
              _turn('生成中', status: ChatTurnStatus.generating),
            ],
            pending: pending,
          ),
        ),
        const [
          (ChatMessageRole.assistant, '开场'),
          (ChatMessageRole.user, '一 问'),
          (ChatMessageRole.assistant, '一 答'),
          (ChatMessageRole.user, '现在问'),
        ],
      );
    });

    test('the history ends at the turn being answered, found by its id', () {
      // A retry answers a turn that already holds an older reply.
      expect(
        _values(
          buildChatHistory(
            opening: '开场',
            turns: [_turn('一'), _turn('now'), _turn('二')],
            pending: pending,
          ),
        ),
        const [
          (ChatMessageRole.assistant, '开场'),
          (ChatMessageRole.user, '一 问'),
          (ChatMessageRole.assistant, '一 答'),
          (ChatMessageRole.user, '现在问'),
        ],
      );
    });

    test('a blank greeting is not sent', () {
      for (final opening in ['', ' \n\t ']) {
        expect(
          _values(
            buildChatHistory(
              opening: opening,
              turns: const [],
              pending: pending,
            ),
          ),
          const [(ChatMessageRole.user, '现在问')],
        );
      }
    });
  });

  group('contextNotes', () {
    String expand(String text) => text.replaceAll('{{char}}', '青禾').trim();
    final lore = ActivatedLore(
      before: const ['不在对话里'],
      atDepth: const [
        (depth: 2, role: PromptRole.user, text: ' 世界书 '),
        (depth: 0, role: PromptRole.system, text: ' '),
      ],
    );

    test('card note, persona at a depth, then worldbook text', () {
      expect(
        contextNotes(
          character: _card(
            note: const CharacterDepthPrompt(
              prompt: ' {{char}}的提示 ',
              depth: 3,
              role: PromptRole.assistant,
            ),
          ),
          persona: const Persona(
            id: 'p',
            name: '旅人',
            description: '认识{{char}}。',
            placement: PersonaPlacement.atDepth,
            depth: 1,
            role: PromptRole.user,
          ),
          lore: lore,
          expand: expand,
        ),
        const [
          (
            depth: 3,
            order: defaultNoteOrder,
            role: PromptRole.assistant,
            text: '青禾的提示',
          ),
          (
            depth: 1,
            order: defaultNoteOrder,
            role: PromptRole.user,
            text: '认识青禾。',
          ),
          (
            depth: 2,
            order: defaultNoteOrder,
            role: PromptRole.user,
            text: '世界书',
          ),
        ],
      );
    });

    test('a persona placed elsewhere and empty texts add no note', () {
      for (final placement in [
        PersonaPlacement.inPrompt,
        PersonaPlacement.none,
      ]) {
        expect(
          contextNotes(
            character: _card(
              note: const CharacterDepthPrompt(prompt: '  ', depth: 1),
            ),
            persona: Persona(
              id: 'p',
              name: '旅人',
              description: '背着相机。',
              placement: placement,
            ),
            lore: const ActivatedLore.none(),
            expand: expand,
          ),
          isEmpty,
        );
      }
      expect(
        contextNotes(
          character: _card(),
          persona: null,
          lore: const ActivatedLore.none(),
          expand: expand,
        ),
        isEmpty,
      );
    });
  });

  group('injectAtDepth', () {
    test('counts depth from the end and stops at the first message', () {
      expect(
        _values(
          injectAtDepth(_history, [
            _note('末尾', depth: 0),
            _note('倒数第一条之前', depth: 1),
            _note('恰好最前', depth: 3),
            _note('超出历史', depth: 999, order: 1),
          ]),
        ),
        const [
          (ChatMessageRole.system, '超出历史'),
          (ChatMessageRole.system, '恰好最前'),
          (ChatMessageRole.user, '一'),
          (ChatMessageRole.assistant, '二'),
          (ChatMessageRole.system, '倒数第一条之前'),
          (ChatMessageRole.user, '三'),
          (ChatMessageRole.system, '末尾'),
        ],
      );
    });

    test('orders ascend, roles follow in a fixed sequence, equals merge', () {
      final result = injectAtDepth(_history, [
        _note('系统甲', depth: 1),
        _note('用户', depth: 1, role: PromptRole.user),
        _note('靠后', depth: 1, order: 200, role: PromptRole.assistant),
        _note('系统乙', depth: 1),
        _note('角色', depth: 1, role: PromptRole.assistant),
        _note('靠前', depth: 1, order: 0),
      ]);

      expect(_values(result).sublist(2, 7), const [
        (ChatMessageRole.system, '靠前'),
        (ChatMessageRole.assistant, '角色'),
        (ChatMessageRole.user, '用户'),
        (ChatMessageRole.system, '系统甲\n系统乙'),
        (ChatMessageRole.assistant, '靠后'),
      ]);
      expect(result.length, _history.length + 5);
    });

    test('nothing to place returns the history itself', () {
      expect(injectAtDepth(_history, const []), same(_history));
      expect(_values(injectAtDepth(const [], [_note('唯一', depth: 4)])), const [
        (ChatMessageRole.system, '唯一'),
      ]);
    });
  });

  group('cardInstruction', () {
    final context = MacroContext(charName: '青禾', userName: '旅人');

    test('the card text stands in and may quote what it replaces', () {
      expect(cardInstruction(' 只写{{char}}。 ', '原文', context), '只写青禾。');
      expect(
        cardInstruction('{{original}}再问候{{user}}。', '扮演{{char}}。', context),
        '扮演青禾。再问候旅人。',
      );
    });

    test('a card that says nothing leaves the original, expanded', () {
      expect(cardInstruction('', ' 扮演{{char}}。 ', context), '扮演青禾。');
      expect(cardInstruction(' \n', '', context), isEmpty);
      // Quoting an empty original is saying nothing.
      expect(cardInstruction(' {{original}} ', '', context), isEmpty);
    });
  });

  test('example dialogue splits on its separator, whatever its case', () {
    expect(exampleBlocks('<START>\n甲\n<start>\n乙\n<Start>\n \n'), ['甲', '乙']);
    expect(exampleBlocks(' 没有分隔 '), ['没有分隔']);
    expect(exampleBlocks(' \n'), isEmpty);
  });

  test('prompts can quote the latest messages of the history', () {
    final context = withHistoryMacros(
      MacroContext(charName: '青禾', userName: '旅人'),
      _history,
    );

    expect(context.values[MacroValue.lastMessage], '三');
    expect(context.values[MacroValue.lastUserMessage], '三');
    expect(context.values[MacroValue.lastCharMessage], '二');
  });
}
