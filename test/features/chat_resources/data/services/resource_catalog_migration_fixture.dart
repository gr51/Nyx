// 按历史固定键构造混合迁移样本，并提供保留顺序和全部字段的快捷短语值投影。
import 'dart:convert';

import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import 'st_preset_fixture.dart';

List<Map<String, Object>> migrationQuickPhraseValues(
  Iterable<QuickPhrase> phrases,
) => [
  for (final phrase in phrases)
    {
      'id': phrase.id,
      'name': phrase.name,
      'revision': phrase.revision,
      'actionName': phrase.actionName,
      'text': phrase.text,
    },
];

Map<String, Object?> syntheticMigrationRegexDocument() => {
  'scriptName': '合成正则',
  'findRegex': r'/(tower)/g',
  'replaceString': r'<$1>',
  'trimStrings': [' '],
  'placement': [3, 1, 77, 6, 5, 2],
  'scriptType': 'PRESET',
  'markdownOnly': true,
  'promptOnly': true,
  'disabled': false,
  'runOnEdit': true,
  'substituteRegex': 2,
  'minDepth': 1,
  'maxDepth': 4,
  'future': {'nested': [null, true, '合成未知值']},
};

/// Fixed historical keys, independent of the current persistence encoder.
Map<String, Object?> syntheticMixedLegacyCatalog(int version) {
  if (version < 6 || version > 9) {
    throw ArgumentError.value(version, 'version');
  }
  return {
    'version': version,
    'revision': 3,
    'defaultPresetId': 'preset-old',
    'presets': [
      {
        'id': 'preset-old',
        'name': '合成旧预设',
        'revision': 3,
        'prompts': [
          {
            'id': 'prompt-old',
            'name': '旧正文',
            'slot': null,
            'role': 'system',
            'content': '合成旧正文',
            'enabled': true,
            'depth': 2,
            'order': 42,
            'cardOverride': false,
          },
          {
            'id': 'history-old',
            'name': '旧历史',
            'slot': 'history',
            'role': 'system',
            'content': '',
            'enabled': true,
            'depth': null,
            'order': 100,
            'cardOverride': true,
          },
        ],
        'sampling': {
          'temperature': 0.7,
          'topP': 0.9,
          'frequencyPenalty': null,
          'presencePenalty': 0.2,
          'maxTokens': 512,
        },
        'newChatPrompt': '合成旧开场',
        'newExampleChatPrompt': '合成旧示例',
        'squashSystemMessages': true,
        if (version >= 9) 'stSource': {
          'document': syntheticLegacyV9PresetSource(),
          'promptIds': ['prompt-old', 'history-old'],
          'characterId': 'role-a',
        },
      },
    ],
    'worldbooks': [
      {
        'id': 'worldbook-old',
        'name': '合成世界书',
        'revision': 3,
        'entries': [
          {
            'id': 'entry-old',
            'name': '',
            'keys': ['塔'],
            'secondaryKeys': [],
            'logic': 'andAny',
            'content': '合成钟楼',
            'constant': false,
            'enabled': true,
            'order': 100,
            'position': 'beforeCharacter',
            'depth': 4,
            'role': 'system',
            'probability': 100,
            'caseSensitive': null,
            'matchWholeWords': null,
            'scanDepth': null,
            'excludeRecursion': false,
            'preventRecursion': false,
            'delayUntilRecursion': false,
            if (version >= 7) ...{
              'sticky': 2,
              'cooldown': 3,
              'delay': 1,
            },
            'ignoreBudget': false,
            'group': '',
            'groupOverride': false,
            'groupWeight': 100,
          },
        ],
      },
    ],
    'regexRules': [
      {
        'id': 'regex-old',
        'name': '合成正则',
        'revision': 3,
        'pattern': r'/(tower)/g',
        'replacement': r'<$1>',
        'trim': [' '],
        'placements': ['userInput', 'worldInfo', 'aiOutput'],
        if (version >= 8) ...{
          'scriptPlacements': [
            'slashCommand', 'userInput', 'reasoning', 'worldInfo', 'aiOutput',
          ],
          'scriptType': 'preset',
          'scriptSource': {
            'document': jsonEncode(syntheticMigrationRegexDocument()),
            'fallbackName': '合成正则来源',
          },
        },
        'scope': 'displayAndPrompt',
        'enabled': true,
        'runOnEdit': true,
        'literalReplacement': false,
        'macros': 'escaped',
        'minDepth': 1,
        'maxDepth': 4,
      },
    ],
    'quickPhrases': [
      {
        'id': 'phrase-old',
        'name': '合成短语',
        'revision': 3,
        'actionName': '插入',
        'text': '合成短语正文',
      },
    ],
  };
}

/// A v9 archive with two projected prompts, multiple owners and opaque slots.
String syntheticLegacyV9PresetSource() => '\uFEFF \n${jsonEncode({
  'temperature': 0.7,
  'top_p': 0.9,
  'presence_penalty': 0.2,
  'openai_max_tokens': 512,
  'new_chat_prompt': '合成旧开场',
  'new_example_chat_prompt': '合成旧示例',
  'squash_system_messages': true,
  'future': {'null': null, 'opaque': [7, '保留']},
  'prompts': [
    {
      'identifier': 'legacy/text', 'name': '旧正文', 'role': 'system',
      'content': '合成旧正文', 'injection_position': 1,
      'injection_depth': 2, 'injection_order': 42, 'forbid_overrides': true,
      'unknown': null,
    },
    {'identifier': 'chatHistory', 'name': '旧历史', 'marker': true},
    {'identifier': 'future-marker', 'marker': true, 'content': '仅归档'},
    null,
    17,
  ],
  'prompt_order': [
    {
      'character_id': 'role-a', 'future_owner': null,
      'order': [
        {'identifier': 'legacy/text', 'enabled': true, 'unknown': [1]},
        {'identifier': 'chatHistory', 'enabled': true},
      ],
    },
    {
      'character_id': 'role-b',
      'order': [
        {'identifier': 'chatHistory', 'enabled': true},
        {'identifier': 'legacy/text', 'enabled': false},
      ],
    },
  ],
})}\n';

/// Compare only historical keys after checking v10's required defaults.
Map<String, dynamic> legacyWorldbookProjection(Map<String, dynamic> stored) => {
  for (final field in stored.entries)
    if (field.key != 'source' && field.key != 'entries') field.key: field.value,
  'entries': [
    for (final entry in (stored['entries'] as List).cast<Map<String, dynamic>>())
      {
        for (final field in entry.entries)
          if (field.key != 'compatibility') field.key: field.value,
      },
  ],
};

const syntheticMigrationLexeme = '0.123456789012345678901234567890';

String syntheticMigrationPresetSource() {
  final text = const JsonEncoder.withIndent('  ')
      .convert(syntheticStPresetDocument())
      .replaceFirst('{\n', '{\n  "future_lexeme": $syntheticMigrationLexeme,\n');
  return '\uFEFF \n$text\n';
}

Preset syntheticEditedMigrationPreset() {
  var next = 0;
  final imported = importStPreset(
    utf8.encode(syntheticMigrationPresetSource()),
    name: '合成归档预设',
    characterId: 'role-a',
    newId: () => 'migration-${++next}',
  );
  return imported.copyWith(
    newChatPrompt: '本地开场',
    prompts: [
      for (final prompt in imported.prompts)
        if (prompt.slot == PresetSlot.main)
          prompt.copyWith(enabled: true)
        else if (prompt.content == '合成正文')
          prompt.copyWith(content: '本地编辑正文')
        else
          prompt,
    ],
  );
}
