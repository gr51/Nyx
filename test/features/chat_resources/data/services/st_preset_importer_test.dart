// 验证 SillyTavern 预设 JSON 的导入：条目顺序与开关、插入位置、采样参数及各类不可用文件。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

Map<String, dynamic> _marker(String identifier, String name) => {
  'identifier': identifier,
  'name': name,
  'system_prompt': true,
  'marker': true,
};

Map<String, dynamic> _item(String identifier, [bool enabled = true]) => {
  'identifier': identifier,
  'enabled': enabled,
};

/// A file in the shape SillyTavern exports, written for this test.
Map<String, dynamic> _file() => {
  'temperature': 0.9,
  'top_p': 0.95,
  'frequency_penalty': 0,
  'presence_penalty': 0.3,
  'openai_max_tokens': 600,
  'openai_max_context': 32000,
  'stream_openai': true,
  'new_chat_prompt': '[新的一幕]',
  'new_example_chat_prompt': '[范例]',
  'squash_system_messages': true,
  'prompts': [
    {
      'identifier': 'main',
      'name': 'Main Prompt',
      'system_prompt': true,
      'role': 'system',
      'content': '写 {{char}} 的下一段回复。',
      'forbid_overrides': true,
    },
    _marker('worldInfoBefore', 'World Info (before)'),
    _marker('personaDescription', 'Persona Description'),
    _marker('charDescription', 'Char Description'),
    _marker('charPersonality', 'Char Personality'),
    _marker('scenario', 'Scenario'),
    _marker('worldInfoAfter', 'World Info (after)'),
    _marker('dialogueExamples', 'Chat Examples'),
    _marker('chatHistory', 'Chat History'),
    _marker('groupNudge', 'Group Nudge'),
    {
      'identifier': 'jailbreak',
      'name': 'Post-History Instructions',
      'system_prompt': true,
      'role': 'system',
      'content': '只写一段。',
    },
    {
      'identifier': '3f2a9c1e-77aa-4b0f-9a40-5d1c2e8b7a10',
      'name': '文风',
      'role': 'user',
      'content': '多写动作，少写心理。',
      'injection_position': 1,
      'injection_depth': 2,
      'injection_order': 40,
    },
    {
      'identifier': 'continue only',
      'name': '续写提示',
      'role': 'assistant',
      'content': '接着写。',
      'injection_trigger': ['continue'],
    },
    {'identifier': 'unused', 'name': '备用', 'content': '暂不使用。'},
  ],
  'prompt_order': [
    {
      'character_id': 100000,
      'order': [_item('main', false), _item('chatHistory')],
    },
    {
      'character_id': 100001,
      'order': [
        _item('main'),
        _item('worldInfoBefore'),
        _item('charDescription'),
        _item('charPersonality', false),
        _item('scenario'),
        _item('personaDescription'),
        _item('groupNudge'),
        _item('worldInfoAfter'),
        _item('dialogueExamples'),
        _item('3f2a9c1e-77aa-4b0f-9a40-5d1c2e8b7a10'),
        _item('chatHistory'),
        _item('continue only'),
        _item('jailbreak'),
        _item('main'),
        _item('missing-definition'),
      ],
    },
  ],
};

Preset _import(Object? json, {String name = '我的预设'}) {
  var next = 0;
  return importStPreset(
    utf8.encode(jsonEncode(json)),
    name: name,
    newId: () => 'new-${++next}',
  );
}

Matcher _fails(ResourceImportIssue issue) => throwsA(
  isA<ResourceImportException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  test('prompts follow the shared order list with its switches', () {
    final preset = _import(_file());

    // Prompts take their fresh ids first, the preset itself the next one.
    expect(preset.id, 'new-2');
    expect(preset.name, '我的预设');
    expect(preset.revision, 0);
    expect(checkPreset(preset), isNull);
    expect(preset.prompts.map((p) => (p.slot, p.name, p.enabled)), const [
      (PresetSlot.main, 'Main Prompt', true),
      (PresetSlot.loreBefore, 'World Info (before)', true),
      (PresetSlot.description, 'Char Description', true),
      (PresetSlot.personality, 'Char Personality', false),
      (PresetSlot.scenario, 'Scenario', true),
      (PresetSlot.persona, 'Persona Description', true),
      // The group marker has nothing to send and is left out.
      (PresetSlot.loreAfter, 'World Info (after)', true),
      (PresetSlot.examples, 'Chat Examples', true),
      (null, '文风', true),
      (PresetSlot.history, 'Chat History', true),
      // Reserved for another kind of generation.
      (null, '续写提示', false),
      (PresetSlot.postHistory, 'Post-History Instructions', true),
      // Defined but never ordered: kept, switched off.
      (null, '备用', false),
    ]);
  });

  test('text, role, placement and card override are carried over', () {
    final prompts = {for (final p in _import(_file()).prompts) p.name: p};

    final main = prompts['Main Prompt']!;
    expect(main.id, 'main');
    expect(main.content, '写 {{char}} 的下一段回复。');
    expect(main.cardOverride, isFalse);
    expect(main.depth, isNull);
    final closing = prompts['Post-History Instructions']!;
    expect(closing.content, '只写一段。');
    expect(closing.cardOverride, isTrue);

    final style = prompts['文风']!;
    expect(style.id, '3f2a9c1e-77aa-4b0f-9a40-5d1c2e8b7a10');
    expect(style.role, PromptRole.user);
    expect(style.content, '多写动作，少写心理。');
    expect((style.depth, style.order), (2, 40));

    final resume = prompts['续写提示']!;
    // An identifier that cannot be an id here gets a fresh one.
    expect(resume.id, 'new-1');
    expect(resume.role, PromptRole.assistant);
    expect((resume.depth, resume.order), (null, PresetPrompt.defaultOrder));
    // A slot filled from the conversation keeps no text of its own.
    expect(prompts['Char Description']!.content, isEmpty);
  });

  test('sampling, headings and squashing come from the file', () {
    final preset = _import(_file());

    expect(
      preset.sampling,
      const SamplingParameters(
        temperature: 0.9,
        topP: 0.95,
        // Zero is what providers assume anyway.
        frequencyPenalty: null,
        presencePenalty: 0.3,
        maxTokens: 600,
      ),
    );
    expect(preset.newChatPrompt, '[新的一幕]');
    expect(preset.newExampleChatPrompt, '[范例]');
    expect(preset.squashSystemMessages, isTrue);
  });

  test('missing or odd settings fall back without failing the import', () {
    final file = _file()
      ..remove('new_chat_prompt')
      ..remove('squash_system_messages')
      ..remove('top_p')
      ..['new_example_chat_prompt'] = ''
      ..['temperature'] = 9
      ..['presence_penalty'] = -7
      ..['frequency_penalty'] = 'high'
      ..['openai_max_tokens'] = 0;
    final preset = _import(file, name: ' \n ');

    expect(preset.name, '导入的预设');
    expect(
      preset.sampling,
      const SamplingParameters(temperature: 2, presencePenalty: -2),
    );
    expect(preset.newChatPrompt, '[Start a new Chat]');
    // An emptied heading stays empty.
    expect(preset.newExampleChatPrompt, isEmpty);
    expect(preset.squashSystemMessages, isFalse);
  });

  test('an older file is read from the order list it has', () {
    final file = _file();
    (file['prompt_order'] as List).removeLast();
    final preset = _import(file);

    expect(preset.prompts.take(2).map((p) => (p.slot, p.enabled)), const [
      (PresetSlot.main, false),
      (PresetSlot.history, true),
    ]);
    expect(preset.prompts.skip(2).any((p) => p.enabled), isFalse);
    expect(checkPreset(preset), isNull);
  });

  test('the history is always present and switched on', () {
    final file = _file();
    final prompts = file['prompts'] as List
      ..removeWhere((p) => (p as Map)['identifier'] == 'chatHistory');
    file['prompt_order'] = [
      {
        'character_id': 7,
        'order': [_item('main'), _item('jailbreak')],
      },
    ];
    final added = _import(file).prompts;
    // Placed before the closing instruction, where a conversation belongs.
    expect(added.take(3).map((p) => p.slot), const [
      PresetSlot.main,
      PresetSlot.history,
      PresetSlot.postHistory,
    ]);
    expect(added[1].enabled, isTrue);

    prompts.add(_marker('chatHistory', 'Chat History'));
    file['prompt_order'] = [
      {
        'character_id': 100001,
        'order': [_item('chatHistory', false), _item('main')],
      },
    ];
    final forced = _import(file).prompts;
    expect(
      (forced.first.slot, forced.first.enabled),
      (PresetSlot.history, true),
    );

    // No order at all: everything is kept, only the history is sent.
    file.remove('prompt_order');
    final unordered = _import(file).prompts;
    expect(unordered.where((p) => p.enabled).map((p) => p.slot), const [
      PresetSlot.history,
    ]);
  });

  test('names and numbers are brought within what a preset allows', () {
    final preset = _import({
      'prompts': [
        {
          'identifier': 'a',
          'name': '  第一行\n第二行\t ',
          'content': 'x\u0000y',
          'injection_position': 1,
          'injection_depth': 5000,
          'injection_order': -3,
        },
        {'identifier': 'b', 'name': ''.padRight(200, '名'), 'content': ''},
        {'identifier': 'c', 'content': 'unnamed', 'injection_position': 1},
        {'identifier': 'c', 'name': '同名定义', 'content': 'ignored'},
        'not a prompt',
        {'name': '没有标识'},
      ],
      'new_chat_prompt': ''.padRight(600, '标'),
    });
    final [a, b, c, history] = preset.prompts;

    expect(a.name, '第一行 第二行');
    expect(a.content, 'xy');
    expect((a.depth, a.order), (PresetPrompt.maxDepth, 0));
    expect(b.name.length, ResourceCatalogLimits.name);
    expect((c.name, c.content), ('c', 'unnamed'));
    expect(
      (c.depth, c.order),
      (PresetPrompt.defaultDepth, PresetPrompt.defaultOrder),
    );
    expect(history.slot, PresetSlot.history);
    expect(preset.newChatPrompt.length, ResourceCatalogLimits.presetHeading);
    expect(checkPreset(preset), isNull);
  });

  test('a file that starts with a byte order mark is read all the same', () {
    final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode(jsonEncode(_file()))];

    expect(importStPreset(bytes, name: '带标记').prompts, isNotEmpty);
  });

  test('files that are not presets say so', () {
    for (final bytes in [
      utf8.encode('{"prompts": ['),
      const [0xff, 0xfe, 0x00],
      const <int>[],
    ]) {
      expect(
        () => importStPreset(bytes, name: 'x'),
        _fails(ResourceImportIssue.unreadable),
      );
    }
    for (final json in [
      const [],
      'preset',
      const {'temperature': 1},
      const {'prompts': 'none'},
      // A character card is JSON too.
      const {'spec': 'chara_card_v2', 'data': {}},
    ]) {
      expect(() => _import(json), _fails(ResourceImportIssue.unrecognized));
    }
  });

  test('more than a preset may hold is too large', () {
    final long = ''.padRight(ResourceCatalogLimits.promptContent + 1, 'x');
    expect(
      () => _import({
        'prompts': [
          {'identifier': 'a', 'content': long},
        ],
      }),
      _fails(ResourceImportIssue.tooLarge),
    );
    expect(
      () => _import({
        'prompts': [
          for (var index = 0; index < ResourceCatalogLimits.prompts; index++)
            {'identifier': 'p$index', 'content': 'x'},
        ],
      }),
      // The history that is always added is one prompt too many.
      _fails(ResourceImportIssue.tooLarge),
    );
    final fits = ''.padRight(ResourceCatalogLimits.promptContent, 'x');
    expect(
      () => _import({
        'prompts': [
          for (var index = 0; index < 9; index++)
            {'identifier': 'p$index', 'content': fits},
        ],
      }),
      _fails(ResourceImportIssue.tooLarge),
    );
  });
}
