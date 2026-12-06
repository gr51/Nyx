// 验证领域兼容入口复用既有归档合并，且角色检查、升级和校验都不改变输入。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_compatibility.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

import 'st_preset_fixture.dart';

void main() {
  const compatibility = StPresetCompatibility();

  test('native drafts need no archive and remain unchanged', () {
    final native = newPresetDraft(id: 'native');
    expect(compatibility.prepareEditorDraft(native), same(native));
    expect(
      compatibility.selectCharacter(native, characterId: 'other'),
      same(native),
    );
    final details = compatibility.inspect(native, currentCharacter: true);
    expect(details.preset, same(native));
    expect(details.orderOwners, isEmpty);
    expect(details.diagnostics, isEmpty);
    expect(() => compatibility.validateArchiveEdits(native), returnsNormally);
  });

  test(
    'current-character inspection isolates owners and preserves the archive',
    () {
      final preset = importSyntheticStPreset(characterId: 'role-a');
      final archive = preset.stSource!.document;
      final a = compatibility.inspect(preset);
      final b = compatibility.inspect(
        preset,
        currentCharacter: true,
        characterId: 'role-b',
      );
      final absent = compatibility.inspect(
        preset,
        currentCharacter: true,
        characterId: 'missing',
      );
      final shared = compatibility.inspect(preset, currentCharacter: true);
      expect(a.preset, same(preset));
      expect(a.orderOwners, ['role-a', 'role-b', '100001']);
      expect(a.preset.prompts.first.enabled, isTrue);
      expect(b.preset.prompts.first.name, '主提示');
      expect(
        b.preset.prompts.singleWhere((p) => p.name == '自定义').enabled,
        isFalse,
      );
      expect(
        absent.preset.prompts.map((p) => (p.name, p.enabled)),
        shared.preset.prompts.map((p) => (p.name, p.enabled)),
      );
      expect(
        a.diagnostics.map((i) => i.field),
        containsAll([
          'unknown_marker',
          'unknown_document_field',
          'unknown_order_entry_field',
        ]),
      );
      expect(() => a.orderOwners.add('owner'), throwsUnsupportedError);
      expect(() => a.diagnostics.clear(), throwsUnsupportedError);
      expect(preset.stSource!.characterId, 'role-a');
      expect(preset.stSource!.document, archive);
      expect(
        jsonDecode(utf8.decode(StPresetExporter.encode(preset))),
        syntheticStPresetDocument(),
      );
    },
  );

  test(
    'switching merges the complete unsaved draft and retains unknown fields',
    () {
      final original = importSyntheticStPreset(characterId: 'role-a');
      final prompts = original.prompts.toList();
      final draft = original.copyWith(
        name: '草稿名称',
        contextTokens: () => 8192,
        newChatPrompt: '未保存格式修改',
        prompts: [
          prompts[1],
          prompts[0].copyWith(content: '未保存正文', enabled: false),
          ...prompts.skip(2),
        ],
      );
      final selected = compatibility.selectCharacter(
        draft,
        characterId: 'role-b',
      );
      final restored = compatibility.selectCharacter(
        selected,
        characterId: 'role-a',
      );
      final document =
          jsonDecode(utf8.decode(StPresetExporter.encode(selected))) as Map;
      final definitions = document['prompts'] as List;
      expect(selected.name, '草稿名称');
      expect(selected.contextTokens, 8192);
      expect(selected.newChatPrompt, '未保存格式修改');
      expect(
        selected.prompts.singleWhere((p) => p.name == '自定义').content,
        '未保存正文',
      );
      expect(
        selected.prompts.singleWhere((p) => p.name == '自定义').id,
        prompts[0].id,
      );
      expect(
        document['future_setting'],
        syntheticStPresetDocument()['future_setting'],
      );
      expect((definitions.first as Map)['future'], {
        'nested': [1, true],
      });
      expect(restored.prompts.take(2).map((p) => p.id), [
        prompts[1].id,
        prompts[0].id,
      ]);
      expect(
        restored.prompts.singleWhere((p) => p.name == '自定义').enabled,
        isFalse,
      );
      expect(original.prompts.first.content, '合成正文');
      expect(
        jsonDecode(original.stSource!.document),
        syntheticStPresetDocument(),
      );
      expect(
        () => compatibility.validateArchiveEdits(selected),
        returnsNormally,
      );
    },
  );

  test(
    'legacy normal-only bindings upgrade in memory without losing edits',
    () {
      final imported = importSyntheticStPreset(characterId: 'role-a');
      final prompts = imported.prompts
          .where((p) => p.id != 'continue-only')
          .toList();
      final legacy = imported.copyWith(
        prompts: [
          prompts.first.copyWith(content: '旧草稿修改'),
          ...prompts.skip(1),
        ],
        stSource: StPresetSource(
          document: imported.stSource!.document,
          characterId: 'role-a',
          promptIds: prompts.map((p) => p.id).toList(),
        ),
      );
      final upgraded = compatibility.prepareEditorDraft(legacy);
      expect(
        upgraded.stSource!.bindingVersion,
        StPresetBindingVersion.generationModes,
      );
      expect(upgraded.prompts.any((p) => p.id == 'continue-only'), isTrue);
      expect(
        upgraded.prompts.singleWhere((p) => p.name == '自定义').content,
        '旧草稿修改',
      );
      expect(
        legacy.stSource!.bindingVersion,
        StPresetBindingVersion.normalOnly,
      );
      expect(legacy.prompts.any((p) => p.id == 'continue-only'), isFalse);
      expect(compatibility.prepareEditorDraft(upgraded), same(upgraded));
    },
  );

  test(
    'invalid legacy archives stay editable but inspection and saving fail',
    () {
      final broken = newPresetDraft(id: 'broken').copyWith(
        stSource: StPresetSource(document: '{', promptIds: const []),
      );
      expect(compatibility.prepareEditorDraft(broken), same(broken));
      expect(
        () => compatibility.inspect(broken),
        throwsA(isA<ResourceImportException>()),
      );
      expect(
        () => compatibility.validateArchiveEdits(broken),
        throwsA(isA<ResourceExportException>()),
      );
    },
  );
}
