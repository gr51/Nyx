// 验证角色卡提供的宏取值，以及会话外预览文本的展开保持稳定。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';

const _card = CharacterCard(
  id: 'card-1',
  name: '青禾',
  description: '{{char}}的描述',
  personality: '人格',
  scenario: '场景',
  tags: [],
  openingMessage: '你好，{{user}}。',
  systemPrompt: '主提示',
  postHistoryInstructions: '历史后指令',
  messageExample: '<START>\n{{char}}: 示例',
  depthPrompt: CharacterDepthPrompt(prompt: '深度提示'),
  creatorNotes: '作者说明',
  characterVersion: '1.2',
);

void main() {
  test('exposes every card field under its macro name', () {
    final macros = characterMacros(_card, userName: '旅人', persona: '人设描述');

    expect(macros.charName, '青禾');
    expect(macros.userName, '旅人');
    expect(macros.values, {
      MacroValue.persona: '人设描述',
      MacroValue.description: '{{char}}的描述',
      MacroValue.personality: '人格',
      MacroValue.scenario: '场景',
      MacroValue.charPrompt: '主提示',
      MacroValue.charInstruction: '历史后指令',
      MacroValue.messageExamples: '<START>\n{{char}}: 示例',
      MacroValue.depthPrompt: '深度提示',
      MacroValue.creatorNotes: '作者说明',
      MacroValue.greeting: '你好，{{user}}。',
      MacroValue.charVersion: '1.2',
    });
    expect(
      expandMacros('{{description}}｜{{greeting}}｜{{version}}', macros),
      '青禾的描述｜你好，旅人。｜1.2',
    );
  });

  test('defaults to no persona and a neutral user name', () {
    final macros = characterMacros(
      const CharacterCard(
        id: 'plain',
        name: 'A',
        description: '',
        tags: [],
        openingMessage: '',
      ),
    );

    expect(macros.userName, MacroContext.defaultUserName);
    expect(expandMacros('[{{persona}}{{charDepthPrompt}}]', macros), '[]');
  });

  test('preview text is expanded the same way on every build', () {
    expect(previewCharacterText(_card, _card.openingMessage), '你好，User。');
    expect(previewCharacterText(_card, _card.description), '青禾的描述');
    const text = '{{random::晴::雨::雪::雾}}{{roll::1d1000}}';
    expect(
      previewCharacterText(_card, text),
      previewCharacterText(_card, text),
    );
  });
}
