// 验证预设编排：条目顺序与开关、内容填充、世界书各位置、角色卡替换、深度插入、标记与系统消息合并。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_preset_assembler.dart';

import '../../../../support/preset_fixtures.dart';

const _system = ChatMessageRole.system;
const _user = ChatMessageRole.user;
const _assistant = ChatMessageRole.assistant;

const _history = [
  ChatMessage(role: _assistant, content: '开场'),
  ChatMessage(role: _user, content: '问题'),
];
const _traveler = Persona(id: 'p', name: '旅人', description: '{{user}}背着相机。');
final _lore = ActivatedLore(before: const ['钟楼在北边。', '码头在南边。']);

CharacterCard _card({
  String systemPrompt = '',
  String closing = '',
  CharacterDepthPrompt? note,
}) => CharacterCard(
  id: 'card',
  name: '青禾',
  description: '{{char}}是守塔人。',
  personality: '寡言。',
  scenario: '雨夜的钟楼。',
  tags: const [],
  openingMessage: '',
  messageExample:
      '<START>\n{{user}}: 你好\n{{char}}: 嗯。\n<start>\n{{char}}: 又见面了。\n',
  systemPrompt: systemPrompt,
  postHistoryInstructions: closing,
  depthPrompt: note,
);

Preset _standard({bool squash = true}) => presetWithMain(
  'preset',
  '扮演{{char}}。',
).copyWith(squashSystemMessages: squash);

/// The standard preset with its prompts rearranged by [change].
Preset _arranged(
  List<PresetPrompt> Function(Map<String, PresetPrompt> byId) change, {
  bool squash = true,
}) {
  final preset = _standard(squash: squash);
  return preset.copyWith(
    prompts: change({for (final prompt in preset.prompts) prompt.id: prompt}),
  );
}

List<(ChatMessageRole, String)> _request(
  Preset preset, {
  CharacterCard? card,
  Persona? persona = _traveler,
  ActivatedLore? lore,
  List<ChatMessage> history = _history,
}) {
  final character = card ?? _card();
  return assemblePresetRequest(
    preset: preset,
    character: character,
    history: history,
    persona: persona,
    lore: lore ?? _lore,
    macros: characterMacros(
      character,
      userName: persona?.name ?? 'User',
      persona: persona?.description ?? '',
    ),
  ).map((message) => (message.role, message.content)).toList();
}

void main() {
  test('prompts are sent in list order, each filled from the conversation', () {
    expect(_request(_standard(squash: false)), const [
      (_system, '扮演青禾。'),
      (_system, '钟楼在北边。\n码头在南边。'),
      (_system, '旅人背着相机。'),
      (_system, '青禾是守塔人。'),
      (_system, '寡言。'),
      (_system, '雨夜的钟楼。'),
      (_system, '[示例对话]\n旅人: 你好\n青禾: 嗯。'),
      (_system, '[示例对话]\n青禾: 又见面了。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
  });

  test('squashing joins neighbouring system prompts, never the markers', () {
    expect(_request(_standard()), const [
      (_system, '扮演青禾。\n钟楼在北边。\n码头在南边。\n旅人背着相机。\n青禾是守塔人。\n寡言。\n雨夜的钟楼。'),
      (_system, '[示例对话]\n旅人: 你好\n青禾: 嗯。'),
      (_system, '[示例对话]\n青禾: 又见面了。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
  });

  test('a moved prompt moves in the request and one switched off is gone', () {
    final preset = _arranged(
      (p) => [
        p['description']!,
        p['main']!,
        p['loreBefore']!.copyWith(enabled: false),
        p['personality']!.copyWith(enabled: false),
        p['loreAfter']!,
        p['history']!,
        const PresetPrompt(id: 'closing', name: '收尾', content: ' 保持简短。 '),
        p['postHistory']!.copyWith(content: '只写一段。'),
      ],
    );

    expect(_request(preset), const [
      // Worldbook text for a prompt that is off is not sent elsewhere.
      (_system, '青禾是守塔人。\n扮演青禾。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
      // Prompts listed below the history follow it.
      (_system, '保持简短。\n只写一段。'),
    ]);
  });

  test('worldbook text is sent where each entry asked for', () {
    final lore = ActivatedLore(
      before: const ['设定之前'],
      after: const ['设定之后一', '设定之后二'],
      // Worldbook text arrives with its macros already expanded.
      examplesTop: const ['<START>\n旅人: 书里的示例\n青禾: 好。'],
      examplesBottom: const ['没有分隔的示例'],
      atDepth: const [
        (depth: 1, role: PromptRole.system, text: '深度一'),
        (depth: 0, role: PromptRole.user, text: ' 深度零 '),
        (depth: 0, role: PromptRole.system, text: '  '),
      ],
    );

    expect(_request(_standard(squash: false), lore: lore), const [
      (_system, '扮演青禾。'),
      (_system, '设定之前'),
      (_system, '旅人背着相机。'),
      (_system, '青禾是守塔人。'),
      (_system, '寡言。'),
      (_system, '雨夜的钟楼。'),
      (_system, '设定之后一\n设定之后二'),
      (_system, '[示例对话]\n旅人: 书里的示例\n青禾: 好。'),
      (_system, '[示例对话]\n旅人: 你好\n青禾: 嗯。'),
      (_system, '[示例对话]\n青禾: 又见面了。'),
      (_system, '[示例对话]\n没有分隔的示例'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_system, '深度一'),
      (_user, '问题'),
      (_user, '深度零'),
    ]);

    // Without the prompts that carry them only the depth texts remain.
    final bare = _arranged((p) => [p['main']!, p['history']!], squash: false);
    expect(_request(bare, lore: lore), const [
      (_system, '扮演青禾。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_system, '深度一'),
      (_user, '问题'),
      (_user, '深度零'),
    ]);
    expect(_request(bare, lore: const ActivatedLore.none()), const [
      (_system, '扮演青禾。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
  });

  test('content without a prompt to carry it stays out of the request', () {
    final preset = _arranged((p) => [p['main']!, p['history']!], squash: false);

    expect(_request(preset, card: _card(closing: '以{{char}}收尾。')), const [
      (_system, '扮演青禾。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
  });

  test('a prompt keeps the role it is sent as', () {
    final preset = _arranged(
      (p) => [
        p['main']!,
        p['description']!.copyWith(role: PromptRole.user),
        p['scenario']!.copyWith(role: PromptRole.assistant),
        p['personality']!,
        p['examples']!.copyWith(role: PromptRole.user),
        p['history']!,
      ],
    );

    expect(_request(preset).take(6), const [
      (_system, '扮演青禾。'),
      (_user, '青禾是守塔人。'),
      (_assistant, '雨夜的钟楼。'),
      (_system, '寡言。'),
      (_user, '[示例对话]\n旅人: 你好\n青禾: 嗯。'),
      (_user, '[示例对话]\n青禾: 又见面了。'),
    ]);
  });

  test('a card instruction replaces the prompt that allows it', () {
    final card = _card(
      systemPrompt: '{{original}} 用{{char}}的口吻。',
      closing: ' 以{{char}}收尾。 ',
    );
    Preset preset({required bool allow}) => _arranged(
      (p) => [
        p['main']!.copyWith(cardOverride: allow),
        p['history']!,
        p['postHistory']!.copyWith(content: '只写一段。', cardOverride: allow),
      ],
    );

    expect(_request(preset(allow: true), card: card), const [
      (_system, '扮演青禾。 用青禾的口吻。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
      (_system, '以青禾收尾。'),
    ]);
    final own = [
      (_system, '扮演青禾。'),
      (_system, '[开始新的对话]'),
      (_assistant, '开场'),
      (_user, '问题'),
      (_system, '只写一段。'),
    ];
    expect(_request(preset(allow: false), card: card), own);
    // A card that says nothing leaves the preset's own text.
    expect(_request(preset(allow: true)), own);
  });

  test('prompts with a depth join the card, persona and worldbook notes', () {
    final preset = _arranged(
      (p) => [
        p['main']!,
        const PresetPrompt(id: 'late', name: '系统提醒', content: '系统提醒', depth: 1),
        const PresetPrompt(
          id: 'early',
          name: '用户提醒',
          role: PromptRole.user,
          content: '{{lastUserMessage}}要认真回答',
          depth: 1,
          order: 40,
        ),
        p['description']!.copyWith(depth: () => 99),
        p['history']!,
        const PresetPrompt(
          id: 'prefill',
          name: '续写',
          role: PromptRole.assistant,
          content: '（继续）',
          depth: 0,
        ),
      ],
      squash: false,
    );

    expect(
      _request(
        preset,
        card: _card(note: const CharacterDepthPrompt(prompt: '角色提示', depth: 1)),
        persona: const Persona(
          id: 'p',
          name: '旅人',
          description: '背着相机。',
          placement: PersonaPlacement.atDepth,
          depth: 1,
        ),
        lore: ActivatedLore(
          atDepth: const [(depth: 1, role: PromptRole.system, text: '世界书')],
        ),
      ),
      const [
        (_system, '扮演青禾。'),
        (_system, '[开始新的对话]'),
        // Deeper than the history: above its first message.
        (_system, '青禾是守塔人。'),
        (_assistant, '开场'),
        // A lower order comes first; equals of one role share a message.
        (_user, '问题要认真回答'),
        (_system, '系统提醒\n角色提示\n背着相机。\n世界书'),
        (_user, '问题'),
        (_assistant, '（继续）'),
      ],
    );
  });

  test('a persona is sent where its placement says, or not at all', () {
    final preset = _arranged(
      (p) => [p['persona']!, p['history']!],
      squash: false,
    );
    List<(ChatMessageRole, String)> request(PersonaPlacement placement) =>
        _request(
          preset.copyWith(newChatPrompt: ''),
          persona: Persona(
            id: 'p',
            name: '旅人',
            description: '背着相机。',
            placement: placement,
            depth: 0,
            role: PromptRole.user,
          ),
        );

    expect(request(PersonaPlacement.inPrompt), const [
      (_system, '背着相机。'),
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
    expect(request(PersonaPlacement.atDepth), const [
      (_assistant, '开场'),
      (_user, '问题'),
      (_user, '背着相机。'),
    ]);
    expect(request(PersonaPlacement.none), const [
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
    expect(_request(preset.copyWith(newChatPrompt: ''), persona: null), const [
      (_assistant, '开场'),
      (_user, '问题'),
    ]);
  });

  test('markers expand macros and an empty one is left out', () {
    final preset = _arranged((p) => [p['examples']!, p['history']!]);

    expect(
      _request(
        preset.copyWith(
          newChatPrompt: '[{{char}}与{{user}}的对话]',
          newExampleChatPrompt: '',
        ),
      ),
      const [
        (_system, '旅人: 你好\n青禾: 嗯。'),
        (_system, '青禾: 又见面了。'),
        (_system, '[青禾与旅人的对话]'),
        (_assistant, '开场'),
        (_user, '问题'),
      ],
    );
    expect(
      _request(preset.copyWith(newChatPrompt: ' ', newExampleChatPrompt: '例')),
      const [
        (_system, '例\n旅人: 你好\n青禾: 嗯。'),
        (_system, '例\n青禾: 又见面了。'),
        (_assistant, '开场'),
        (_user, '问题'),
      ],
    );
  });

  test('squashing reaches system notes inside the history as well', () {
    final preset = _arranged(
      (p) => [
        p['main']!,
        p['history']!,
        const PresetPrompt(id: 'note', name: '提醒', content: '提醒', depth: 0),
        p['postHistory']!.copyWith(content: '只写一段。'),
      ],
    );

    expect(_request(preset.copyWith(newChatPrompt: '')).last, (
      _system,
      '提醒\n只写一段。',
    ));
  });

  test('the request cannot be changed and the history is sent as written', () {
    const history = [
      ChatMessage(role: _assistant, content: '{{char}}'),
      ChatMessage(role: _user, content: ' {{user}} '),
    ];
    final request = assemblePresetRequest(
      preset: _standard(),
      character: _card(),
      history: history,
    );

    expect(
      request.skip(request.length - 2).map((m) => (m.role, m.content)),
      const [(_assistant, '{{char}}'), (_user, ' {{user}} ')],
    );
    // Without macros of the conversation the character's own apply.
    expect(request.first.content, startsWith('扮演青禾。\n青禾是守塔人。'));
    expect(request.clear, throwsUnsupportedError);
  });
}
