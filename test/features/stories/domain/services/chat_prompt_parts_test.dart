// 验证请求零件：按深度、次序与身份插入提示，以及角色卡指令对原文的替换。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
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

void main() {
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
