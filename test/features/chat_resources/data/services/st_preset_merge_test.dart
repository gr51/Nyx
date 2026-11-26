// 验证 ST 原文与编辑增量的保真往返、角色隔离及含糊编辑拒绝。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

import 'st_preset_fixture.dart';

Map<String, dynamic> _export(Preset preset) =>
    jsonDecode(utf8.decode(StPresetExporter.encode(preset))) as Map<String, dynamic>;

Map<String, dynamic> _definition(Map<String, dynamic> root, String identifier) =>
    (root['prompts'] as List).cast<Map<String, dynamic>>()
        .singleWhere((item) => item['identifier'] == identifier);

Map<String, dynamic> _owner(Map<String, dynamic> root, String id) =>
    (root['prompt_order'] as List).cast<Map<String, dynamic>>()
        .singleWhere((item) => '${item['character_id']}' == id);

Map<String, dynamic> _entry(Map<String, dynamic> owner, String identifier) =>
    (owner['order'] as List).cast<Map<String, dynamic>>()
        .singleWhere((item) => item['identifier'] == identifier);

Preset _replace(Preset preset, PresetPrompt replacement) => preset.copyWith(
  prompts: [
    for (final prompt in preset.prompts)
      prompt.id == replacement.id ? replacement : prompt,
  ],
);

final _unsupported = throwsA(isA<ResourceExportException>().having(
  (error) => error.issue, 'issue', ResourceExportIssue.unsupported,
));

void main() {
  test('all fields survive direct, stored and bundled roundtrips', () {
    final document = syntheticStPresetDocument();
    final text = '${const JsonEncoder.withIndent('  ').convert(document)}\n';
    final bytes = utf8.encode(text);
    final imported = importStPreset(bytes, name: '合成', characterId: 'role-a');
    expect(StPresetExporter.encode(imported), bytes);
    expect(imported.stSource!.document, text);
    expect(_export(imported), document);
    final restored = PresetMapper.decode(jsonDecode(jsonEncode(PresetMapper.encode(imported))));
    expect(restored, imported);
    expect(StPresetExporter.encode(restored), bytes);
    final catalog = ResourceCatalogSnapshot(revision: 1, presets: [imported.withRevision(1)]);
    final saved = ResourceCatalogMapper.decode(ResourceCatalogMapper.encode(catalog));
    expect(StPresetExporter.encode(saved.presets.single), bytes);
    final bundle = ResourceBundleMapper.decode(ResourceBundleMapper.encode(catalog));
    expect(StPresetExporter.encode(bundle.presets.single), bytes);
    final copy = freshBundleDrafts(bundle, ResourceCatalogSnapshot()).whereType<Preset>().single;
    expect(copy.id, isNot(imported.id));
    expect(copy.stSource!.promptIds.toSet().intersection(imported.stSource!.promptIds.toSet()), isEmpty);
    expect(StPresetExporter.encode(copy), bytes);
    expect(copy.stSource!.characterId, 'role-a');
  });

  test('original UTF8 BOM survives no-op export and storage', () {
    final bytes = [0xef, 0xbb, 0xbf, ...utf8.encode(jsonEncode(syntheticStPresetDocument()))];
    final preset = importStPreset(bytes, name: '合成');
    expect(StPresetExporter.encode(preset), bytes);
    final stored = PresetMapper.decode(jsonDecode(jsonEncode(PresetMapper.encode(preset))));
    expect(StPresetExporter.encode(stored), bytes);
  });

  test('edited fields patch only their raw counterparts and selected switch', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    final custom = preset.prompts.first;
    final edited = _replace(preset, custom.copyWith(
      name: '编辑名称', role: PromptRole.assistant, content: '编辑正文',
      depth: () => 5, order: 88, cardOverride: true, enabled: false,
    ));
    final expected = syntheticStPresetDocument();
    _definition(expected, 'external id /?').addAll(<String, Object?>{
      'name': '编辑名称', 'role': 'assistant', 'content': '编辑正文',
      'injection_depth': 5, 'injection_order': 88, 'forbid_overrides': false,
    });
    _entry(_owner(expected, 'role-a'), 'external id /?')['enabled'] = false;
    expect(_export(edited), expected);
    expect(_export(preset), syntheticStPresetDocument());
    final restored = PresetMapper.decode(jsonDecode(jsonEncode(PresetMapper.encode(edited))));
    expect(_export(restored), expected);
    expect(_definition(_export(restored), 'external id /?')['identifier'], isNot(custom.id));
    final relative = _replace(preset, custom.copyWith(depth: () => null));
    final relativeExpected = syntheticStPresetDocument();
    _definition(relativeExpected, 'external id /?')
      ..['injection_position'] = 0
      ..remove('injection_depth');
    expect(_export(relative), relativeExpected);
  });

  test('sampling clear and heading edits preserve untouched raw zero and metadata', () {
    final preset = importSyntheticStPreset();
    final edited = preset.copyWith(
      name: '本地显示名称',
      sampling: const SamplingParameters(topP: 0.4, presencePenalty: 0.2, maxTokens: 512),
      newChatPrompt: '新开场', newExampleChatPrompt: '新示例', squashSystemMessages: true,
    );
    final expected = syntheticStPresetDocument()
      ..remove('temperature')
      ..['top_p'] = 0.4
      ..['new_chat_prompt'] = '新开场'
      ..['new_example_chat_prompt'] = '新示例'
      ..['squash_system_messages'] = true;
    expect(_export(edited), expected);
    expect(_export(edited)['frequency_penalty'], 0);
  });

  test('reorder keeps opaque entries, entry extras and all other owners', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    final edited = preset.copyWith(prompts: [
      preset.prompts[1], preset.prompts[0], ...preset.prompts.skip(2),
    ]);
    final exported = _export(edited);
    final original = syntheticStPresetDocument();
    expect(exported['prompts'], original['prompts']);
    expect(_owner(exported, 'role-b'), _owner(original, 'role-b'));
    expect(_owner(exported, '100001'), _owner(original, '100001'));
    final owner = _owner(exported, 'role-a');
    expect(owner['extra_owner'], 1);
    expect((owner['order'] as List).map((e) => (e as Map)['identifier']), [
      'main', 'external id /?', 'unknown-marker', 'chatHistory',
      'unknown-position', 'continue-only', 'unknown-text',
    ]);
    expect(_entry(owner, 'external id /?')['extra_entry'], {'x': 1});
    expect(_entry(owner, 'unknown-marker'), _entry(_owner(original, 'role-a'), 'unknown-marker'));
  });

  test('editing a fallback for a missing owner creates a private order', () {
    final preset = importSyntheticStPreset(characterId: 'new-owner');
    final edited = _replace(preset, preset.prompts.first.copyWith(enabled: false));
    final exported = _export(edited);
    final original = syntheticStPresetDocument();
    expect((exported['prompt_order'] as List).take(3), original['prompt_order']);
    final owner = _owner(exported, 'new-owner');
    expect(_entry(owner, 'main')['enabled'], false);
    expect(_entry(owner, 'external id /?')['enabled'], false);
    expect(exported['prompts'], original['prompts']);
  });

  test('add and delete local prompts preserve archives and deleted bindings', () {
    final document = <String, dynamic>{
      'prompts': [
        {'identifier': 'local', 'name': '本地', 'content': '正文'},
        {'identifier': 'chatHistory', 'marker': true},
        {'identifier': 'opaque', 'marker': true},
      ],
      'prompt_order': [
        {'character_id': 'only', 'order': [
          {'identifier': 'local', 'enabled': true},
          {'identifier': 'opaque', 'enabled': true},
          {'identifier': 'chatHistory', 'enabled': true},
        ]},
      ],
    };
    final preset = importSyntheticStPreset(document: document, characterId: 'only');
    final edited = preset.copyWith(prompts: [
      preset.prompts.last,
      const PresetPrompt(id: 'added', name: '新增', content: '合成新增', enabled: false),
    ]);
    final exported = _export(edited);
    expect((exported['prompts'] as List).any((p) => (p as Map)['identifier'] == 'local'), isFalse);
    expect(_definition(exported, 'opaque'), {'identifier': 'opaque', 'marker': true});
    expect(_definition(exported, 'added')['content'], '合成新增');
    expect(_entry(_owner(exported, 'only'), 'added')['enabled'], false);
    expect(edited.stSource!.promptIds, contains('local'));
    final catalog = ResourceCatalogSnapshot(revision: 1, presets: [edited.withRevision(1)]);
    final copy = freshBundleDrafts(catalog, ResourceCatalogSnapshot()).whereType<Preset>().single;
    expect(copy.stSource!.promptIds, isNot(contains('local')));
    // A newly created custom prompt has no imported identifier to preserve.
    // Its new draft identity becomes its new ST identifier as for native data.
    final newIdentifier = copy.prompts.last.id;
    _definition(exported, 'added')['identifier'] = newIdentifier;
    _entry(_owner(exported, 'only'), 'added')['identifier'] = newIdentifier;
    expect(_export(copy), exported);
  });

  test('editing an undefined builtin materializes a complete marker definition', () {
    final preset = importSyntheticStPreset(document: {
      'prompts': [],
      'prompt_order': [
        {'character_id': 100001, 'order': [{'identifier': 'chatHistory'}]},
      ],
    });
    final edited = _replace(
      preset,
      preset.prompts.single.copyWith(name: '编辑历史'),
    );
    final definition = _definition(_export(edited), 'chatHistory');
    expect(definition['name'], '编辑历史');
    expect(definition['marker'], isTrue);
    expect(definition['system_prompt'], isTrue);
    expect(definition['content'], '');
    final restored = importStPreset(StPresetExporter.encode(edited), name: '合成');
    expect(restored.prompts.single.name, '编辑历史');
    expect(restored.prompts.single.slot, PresetSlot.history);
  });

  test('enabling an unordered definition changes only the selected owner', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    final unordered = preset.prompts.singleWhere((p) => p.id == 'unknown-text');
    final edited = _replace(preset, unordered.copyWith(enabled: true));
    final expected = syntheticStPresetDocument();
    (_owner(expected, 'role-a')['order'] as List).add({
      'identifier': 'unknown-text', 'enabled': true,
    });
    expect(_export(edited), expected);
    final restored = importSyntheticStPreset(
      document: _export(edited), characterId: 'role-a',
    );
    expect(restored.prompts.singleWhere((p) => p.id == 'unknown-text').enabled, isTrue);
  });

  test('main and post-history card override edits patch forbid_overrides', () {
    final document = syntheticStPresetDocument();
    (document['prompts'] as List).add({
      'identifier': 'jailbreak', 'name': '后置', 'content': '合成后置',
      'forbid_overrides': true,
    });
    final preset = importSyntheticStPreset(document: document);
    final edited = preset.copyWith(prompts: [
      for (final prompt in preset.prompts)
        prompt.slot == PresetSlot.main || prompt.slot == PresetSlot.postHistory
            ? prompt.copyWith(cardOverride: true)
            : prompt,
    ]);
    final expected = syntheticStPresetDocument();
    (expected['prompts'] as List).add({
      'identifier': 'jailbreak', 'name': '后置', 'content': '合成后置',
      'forbid_overrides': false,
    });
    _definition(expected, 'main')['forbid_overrides'] = false;
    expect(_export(edited), expected);
  });

  test('duplicate definitions stay opaque through an unedited roundtrip', () {
    final document = <String, dynamic>{
      'prompts': [
        {'identifier': 'duplicate', 'content': '甲'},
        {'identifier': 'duplicate', 'content': '乙', 'unknown': [1, 2]},
      ],
      'prompt_order': [
        {'character_id': 100001, 'order': [{'identifier': 'duplicate'}]},
      ],
    };
    final preset = importSyntheticStPreset(document: document);
    expect(preset.prompts.single.slot, PresetSlot.history);
    expect(diagnoseStPreset(preset).map((i) => i.field), contains('duplicate_identifier'));
    expect(_export(preset), document);
  });

  test('ambiguous deletion, identifier collision and duplicate-order edits fail explicitly', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    expect(() => StPresetExporter.encode(preset.copyWith(prompts: preset.prompts.skip(1).toList())), _unsupported);
    for (final id in ['unknown-marker', 'main', 'dangling']) {
      final document = syntheticStPresetDocument();
      (_owner(document, 'role-a')['order'] as List).add({'identifier': 'dangling'});
      final base = importSyntheticStPreset(document: document, characterId: 'role-a');
      expect(() => StPresetExporter.encode(base.copyWith(prompts: [
        ...base.prompts, PresetPrompt(id: id, name: '碰撞', content: '合成'),
      ])), _unsupported);
    }
    final duplicate = syntheticStPresetDocument();
    (_owner(duplicate, 'role-a')['order'] as List).add({'identifier': 'main', 'enabled': true});
    final base = importSyntheticStPreset(document: duplicate, characterId: 'role-a');
    expect(_export(base), duplicate);
    expect(diagnoseStPreset(base).map((i) => i.field), contains('prompt_order_entry'));
    expect(() => StPresetExporter.encode(_replace(base, base.prompts.first.copyWith(enabled: false))), _unsupported);
  });

  test('native and legacy projection-only presets still export normally', () {
    final native = newPresetDraft(id: 'native', name: '原生');
    expect(native.stSource, isNull);
    final restored = importStPreset(StPresetExporter.encode(native), name: '重导入');
    expect(restored.prompts.map((p) => p.slot), native.prompts.map((p) => p.slot));
    final legacy = PresetMapper.decodeLegacy({
      'id': 'legacy', 'name': '旧版', 'revision': 1, 'systemPrompt': '旧正文',
    });
    expect(legacy.stSource, isNull);
    expect((_export(legacy)['prompts'] as List).any((p) => (p as Map)['content'] == '旧正文'), isTrue);
  });
}
