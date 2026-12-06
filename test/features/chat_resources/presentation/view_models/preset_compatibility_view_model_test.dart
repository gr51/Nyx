// 只用领域假实现验证呈现状态，确保不依赖数据层的解析或导出函数。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/preset_compatibility_view_model.dart';

Preset _archived() => newPresetDraft(id: 'draft').copyWith(
  stSource: StPresetSource(document: 'opaque archive', promptIds: const []),
);

class _Compatibility implements PresetCompatibility {
  Preset? inspected;
  Preset? selectedDraft;
  Preset? validated;
  String? characterId;
  bool currentCharacter = false;
  bool failInspect = false;
  bool failSelect = false;
  ResourceExportIssue? validationIssue;

  @override
  Preset prepareEditorDraft(Preset preset) => preset;

  @override
  PresetCompatibilityDetails inspect(
    Preset preset, {
    bool currentCharacter = false,
    String? characterId,
  }) {
    if (failInspect) throw StateError('private format diagnostic');
    inspected = preset;
    this.currentCharacter = currentCharacter;
    this.characterId = characterId;
    return PresetCompatibilityDetails(
      preset: preset,
      orderOwners: const ['role-a', 'role-b', '100001'],
      diagnostics: const [StPresetUnsupported('required_history')],
    );
  }

  @override
  Preset selectCharacter(Preset draft, {required String? characterId}) {
    if (failSelect) throw StateError('private format diagnostic');
    selectedDraft = draft;
    this.characterId = characterId;
    return draft.copyWith(
      stSource: StPresetSource(
        document: draft.stSource!.document,
        promptIds: draft.stSource!.promptIds,
        characterId: characterId,
      ),
    );
  }

  @override
  void validateArchiveEdits(Preset draft) {
    validated = draft;
    if (validationIssue case final issue?) throw ResourceExportException(issue);
  }
}

void main() {
  test(
    'order selection sends the whole unsaved draft to the domain service',
    () {
      final compatibility = _Compatibility();
      final original = _archived();
      final model = PresetCompatibilityViewModel(
        original,
        compatibility: compatibility,
      );
      addTearDown(model.dispose);
      final draft = original.copyWith(name: '未保存名称', newChatPrompt: '未保存格式');
      final selected = model.selectOrder(draft, model.owners.indexOf('role-b'));
      expect(compatibility.selectedDraft, same(draft));
      expect(selected!.name, '未保存名称');
      expect(selected.newChatPrompt, '未保存格式');
      expect(selected.stSource!.characterId, 'role-b');
      expect(model.preset, same(selected));
      expect(model.orderLabel, '角色顺序 2');
      expect(model.messages.single, '对话记录始终保留，不受原文开关或生成时机限制。');
      expect(original.name, isNot('未保存名称'));
    },
  );

  test(
    'current character is an explicit domain input and disallows order edits',
    () {
      final compatibility = _Compatibility();
      final model = PresetCompatibilityViewModel(
        _archived(),
        compatibility: compatibility,
        currentCharacter: true,
        characterId: 'role-b',
      );
      addTearDown(model.dispose);
      expect(compatibility.currentCharacter, isTrue);
      expect(compatibility.characterId, 'role-b');
      expect(model.canSelectOrder, isFalse);
      expect(model.selectOrder(_archived(), 1), isNull);
      expect(compatibility.selectedDraft, isNull);
    },
  );

  test(
    'failed selection retains draft state and maps failure without source text',
    () {
      final compatibility = _Compatibility();
      final original = _archived();
      final model = PresetCompatibilityViewModel(
        original,
        compatibility: compatibility,
      );
      addTearDown(model.dispose);
      compatibility.failSelect = true;
      expect(model.selectOrder(original.copyWith(name: '保留修改'), 1), isNull);
      expect(model.preset, same(original));
      expect(model.error, '无法切换顺序，当前编辑已保留；请撤销冲突修改后重试。');
      compatibility.failInspect = true;
      model.update(original);
      expect(model.preset, isNull);
      expect(model.error, '无法读取预设兼容信息，请重新导入原文件。');
      expect(model.error, isNot(contains('private')));
    },
  );

  test('writeability messages come from domain validation categories', () {
    final compatibility = _Compatibility();
    final draft = _archived();
    expect(
      validatePresetArchiveEdits(draft, compatibility: compatibility),
      isNull,
    );
    expect(compatibility.validated, same(draft));
    compatibility.validationIssue = ResourceExportIssue.tooLarge;
    expect(
      validatePresetArchiveEdits(draft, compatibility: compatibility),
      '预设超出文件限制，请减少提示词或缩短正文。',
    );
    compatibility.validationIssue = ResourceExportIssue.unsupported;
    expect(
      validatePresetArchiveEdits(draft, compatibility: compatibility),
      '改动与酒馆原文冲突。请撤销冲突的恢复、删除或排序操作后重试。',
    );
  });
}
