// 验证合成预设按角色隔离顺序，并显式诊断保留但不能执行的字段。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_context.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

import 'st_preset_fixture.dart';

List<(String, bool)> _switches(Preset preset) => [
  for (final prompt in preset.prompts) (prompt.name, prompt.enabled),
];

void main() {
  test('explicit owners and shared defaults never borrow another owner', () {
    final a = importSyntheticStPreset(characterId: 'role-a');
    final b = importSyntheticStPreset(characterId: 'role-b');
    final shared = importSyntheticStPreset();
    final absent = importSyntheticStPreset(characterId: 'role-c');

    expect(_switches(a), [
      ('自定义', true), ('主提示', false), ('历史', true), ('continue-only', true), ('普通自定义', false),
    ]);
    expect(_switches(b), [
      ('主提示', true), ('自定义', false), ('历史', true), ('continue-only', false), ('普通自定义', false),
    ]);
    expect(_switches(shared), [
      ('主提示', true), ('历史', true), ('自定义', false), ('continue-only', false), ('普通自定义', false),
    ]);
    expect(_switches(absent), _switches(shared));
    expect(a.stSource!.characterId, 'role-a');
    expect(shared.stSource!.characterId, isNull);

    final onlyOtherOwner = syntheticStPresetDocument();
    (onlyOtherOwner['prompt_order'] as List).removeLast();
    for (final preset in [
      importSyntheticStPreset(document: onlyOtherOwner),
      importSyntheticStPreset(document: onlyOtherOwner, characterId: 'absent'),
    ]) {
      expect(preset.prompts.where((p) => p.enabled).single.slot, PresetSlot.history);
      expect(diagnoseStPreset(preset).map((i) => i.field), contains('required_history'));
    }
  });

  test('legacy shared owner is used only when the newer shared owner is absent', () {
    final document = syntheticStPresetDocument();
    final owners = document['prompt_order'] as List;
    owners.add({
      'character_id': 100000,
      'order': [
        {'identifier': 'main', 'enabled': false},
        {'identifier': 'chatHistory', 'enabled': true},
      ],
    });
    expect(importSyntheticStPreset(document: document).prompts.first.enabled, isTrue);
    owners.removeAt(2);
    final older = importSyntheticStPreset(document: document);
    expect(older.prompts.first.slot, PresetSlot.main);
    expect(older.prompts.first.enabled, isFalse);
  });

  test('unknown text identifiers compile, unknown markers and unsafe rules do not', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    expect(preset.prompts.first.id, 'local-1');
    expect(preset.prompts.first.depth, 3);
    expect(preset.prompts.first.order, 72);
    expect(preset.prompts.first.cardOverride, isFalse);
    expect(preset.prompts.any((p) => p.id == 'unknown-text'), isTrue);
    expect(preset.prompts.any((p) => p.id == 'unknown-marker'), isFalse);
    expect(preset.prompts.any((p) => p.id == 'unknown-position'), isFalse);
    expect(preset.prompts.singleWhere((p) => p.id == 'continue-only').enabled, isTrue);
    expect(diagnoseStPreset(preset).map((i) => i.field), containsAll([
      'unknown_marker', 'injection_position',
      'unknown_document_field', 'unknown_prompt_field',
      'unknown_order_owner_field', 'unknown_order_entry_field',
    ]));
    final diagnostics = diagnoseStPreset(preset);
    expect(diagnostics.any((i) => i.promptIndex == 0), isTrue);
    expect(diagnostics.any((i) => i.orderIndex == 0), isTrue);
    expect(diagnostics.toString(), isNot(contains('external id')));
    expect(diagnostics.toString(), isNot(contains('合成')));
    expect(preset.stSource.toString(), 'StPresetSource(<redacted>)');
    expect(diagnoseStPreset(newPresetDraft(id: 'native')), isEmpty);
  });

  test('unsupported roles, markers, types and special builtins remain archived', () {
    final definitions = <Map<String, Object?>>[
      {'identifier': 'bad-role', 'role': 'tool', 'content': '合成'},
      {'identifier': 'bad-content', 'content': 7},
      {'identifier': 'bad-marker', 'marker': 'yes', 'content': '合成'},
      {'identifier': 'bad-depth', 'injection_position': 1, 'injection_depth': -1},
      {'identifier': 'bad-order', 'injection_order': 1.5},
      {'identifier': 'bad-override', 'forbid_overrides': 'yes'},
      {'identifier': 'bad-system', 'system_prompt': 1},
      {'identifier': 'special-builtin', 'system_prompt': true, 'content': '合成'},
      {'identifier': 'main', 'marker': true, 'content': '合成'},
      {'identifier': 'charDescription', 'marker': true, 'content': '不能忽略的正文'},
      {'identifier': 'dialogueExamples', 'injection_position': 1},
      {'identifier': 'bad-trigger', 'injection_trigger': 'normal'},
    ];
    final document = <String, dynamic>{'prompts': definitions};
    final preset = importSyntheticStPreset(document: document);
    expect(preset.prompts.single.slot, PresetSlot.history);
    expect(diagnoseStPreset(preset).map((i) => i.field), containsAll([
      'role', 'content', 'marker', 'injection_depth', 'injection_order',
      'forbid_overrides', 'system_prompt', 'unknown_system_prompt',
      'builtin_content', 'injection_position', 'injection_trigger',
    ]));
    expect(jsonDecode(utf8.decode(StPresetExporter.encode(preset))), document);
  });

  test('supported triggers stay editable and filter only the request projection', () {
    final document = <String, dynamic>{
      'prompts': [
        {'identifier': 'normal', 'content': '普通', 'injection_trigger': ['normal', 'continue']},
        {'identifier': 'any', 'content': '默认', 'injection_trigger': []},
        {'identifier': 'only-other', 'content': '不执行', 'injection_trigger': ['continue']},
      ],
      'prompt_order': [
        {'character_id': 100001, 'order': [
          {'identifier': 'normal'}, {'identifier': 'any'}, {'identifier': 'only-other'},
        ]},
      ],
    };
    final preset = importSyntheticStPreset(document: document);
    expect(preset.prompts.take(2).every((p) => p.enabled), isTrue);
    expect(preset.prompts.singleWhere((p) => p.id == 'only-other').enabled, isTrue);
    expect(preset.prompts.singleWhere((p) => p.id == 'only-other').generationTriggers.modes, hasLength(1));
    expect(diagnoseStPreset(preset).map((i) => i.field), isNot(contains('injection_trigger')));
    for (final mode in PromptGenerationMode.values) {
      final request = selectStPresetCharacter(preset, characterId: null, generationMode: mode);
      expect(request.prompts.any((p) => p.id == 'normal'),
          mode == PromptGenerationMode.normal || mode == PromptGenerationMode.continueReply);
      expect(request.prompts.any((p) => p.id == 'only-other'),
          mode == PromptGenerationMode.continueReply);
      expect(request.prompts.any((p) => p.id == 'any'), isTrue);
      expect(request.prompts.singleWhere((p) => p.slot == PresetSlot.history).enabled, isTrue);
    }
    expect(jsonDecode(utf8.decode(StPresetExporter.encode(preset))), document);
  });

  test('disabled, malformed and missing history use a diagnosed safe projection', () {
    for (final definition in <Map<String, dynamic>?>[
      null,
      {'identifier': 'chatHistory', 'marker': true},
      {'identifier': 'chatHistory', 'role': 'tool', 'injection_position': 9},
    ]) {
      final document = <String, dynamic>{
        'prompts': [?definition],
        'prompt_order': [
          {'character_id': 100001, 'order': [
            if (definition != null) {'identifier': 'chatHistory', 'enabled': false},
          ]},
        ],
      };
      final preset = importSyntheticStPreset(document: document);
      expect(preset.prompts.single.slot, PresetSlot.history);
      expect(preset.prompts.single.enabled, isTrue);
      expect(checkPreset(preset), isNull);
      expect(diagnoseStPreset(preset).map((i) => i.field), contains('required_history'));
      expect(jsonDecode(utf8.decode(StPresetExporter.encode(preset))), document);
    }
  });

  test('malformed definitions and sanitized settings report fixed field diagnostics', () {
    final document = <String, dynamic>{
      'prompts': [
        null, 'not a prompt', {'name': '缺标识'},
        {'identifier': 'text', 'name': '多\n行', 'content': '甲\u0000乙'},
      ],
      'temperature': 8,
      'top_p': 'wrong',
      'frequency_penalty': -8,
      'presence_penalty': null,
      'openai_max_tokens': 1.5,
      'new_chat_prompt': '甲\u0000乙',
      'new_example_chat_prompt': 7,
      'squash_system_messages': 1,
    };
    final preset = importSyntheticStPreset(document: document);
    expect(preset.prompts.first.content, '甲乙');
    expect(diagnoseStPreset(preset).map((i) => i.field), containsAll([
      'prompt_definition', 'name', 'content', 'temperature', 'top_p',
      'frequency_penalty', 'presence_penalty', 'openai_max_tokens',
      'new_chat_prompt', 'new_example_chat_prompt', 'squash_system_messages',
    ]));
    expect(jsonDecode(utf8.decode(StPresetExporter.encode(preset))), document);
  });

  test('fresh ID exhaustion is bounded for malformed external identifiers', () {
    var calls = 0;
    expect(
      () => importStPreset(
        utf8.encode('{"prompts":[{"identifier":"external / id"}]}'),
        name: '合成',
        newId: () { calls++; return 'invalid / id'; },
      ),
      throwsA(isA<ResourceImportException>().having(
        (error) => error.issue, 'issue', ResourceImportIssue.unrecognized,
      )),
    );
    expect(calls, 32);
  });
}
