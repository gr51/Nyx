// 验证预设编辑与预览通过外层兼容服务升级、选择和验证，失败保留草稿。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/presentation/pages/preset_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_notice.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_scope.dart';

import '../../../../support/pushed_page.dart';

Preset _source() {
  final preset = newPresetDraft(id: 'opaque');
  return preset.copyWith(
    name: '原名称',
    prompts: [preset.prompts.singleWhere((p) => p.slot == PresetSlot.history)],
    stSource: StPresetSource(document: 'opaque archive', promptIds: const []),
  );
}

class _Compatibility implements PresetCompatibility {
  int upgrades = 0;
  int selections = 0;
  int inspections = 0;
  Preset? validated;
  bool rejectSave = true;
  String messageField = 'required_history';

  @override
  Preset prepareEditorDraft(Preset preset) {
    upgrades++;
    return preset.copyWith(
      name: '升级名称',
      stSource: StPresetSource(
        document: preset.stSource!.document,
        promptIds: const [],
        bindingVersion: StPresetBindingVersion.generationModes,
      ),
    );
  }

  @override
  PresetCompatibilityDetails inspect(
    Preset preset, {
    bool currentCharacter = false,
    String? characterId,
  }) {
    inspections++;
    return PresetCompatibilityDetails(
      preset: preset,
      orderOwners: const ['role-a', 'role-b'],
      diagnostics: [StPresetUnsupported(messageField)],
    );
  }

  @override
  Preset selectCharacter(Preset draft, {required String? characterId}) {
    selections++;
    return draft;
  }

  @override
  void validateArchiveEdits(Preset draft) {
    validated = draft;
    if (rejectSave) {
      throw const ResourceExportException(ResourceExportIssue.unsupported);
    }
  }
}

void main() {
  testWidgets(
    'editor uses the scoped service and retains unsaved edits on rejection',
    (tester) async {
      final compatibility = _Compatibility();
      final saved = <Preset>[];
      await openPushedPage<bool>(
        tester,
        (_) => PresetCompatibilityScope(
          compatibility: compatibility,
          child: PresetEditorPage(
            preset: _source(),
            onSave: (preset) async {
              saved.add(preset);
              return null;
            },
          ),
        ),
      );
      expect(compatibility.upgrades, 1);
      expect(find.text('升级名称'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('preset-name')), '未保存名称');
      await pressBarButton(tester, '保存');
      expect(saved, isEmpty);
      expect(compatibility.validated!.name, '未保存名称');
      expect(find.text('未保存名称'), findsOneWidget);
      expect(find.byType(PresetEditorPage), findsOneWidget);
      expect(find.text('改动与酒馆原文冲突。请撤销冲突的恢复、删除或排序操作后重试。'), findsOneWidget);
      compatibility.rejectSave = false;
      await pressBarButton(tester, '保存');
      expect(saved.single.name, '未保存名称');
      expect(find.byType(PresetEditorPage), findsNothing);
      expect(compatibility.upgrades, 1);
    },
  );

  testWidgets(
    'notice rebinds when the outer service changes without touching callers',
    (tester) async {
      final first = _Compatibility();
      final next = _Compatibility()..messageField = 'openai_max_context';
      final preset = _source();
      final notice = PresetCompatibilityNotice(preset: preset, showOrder: true);
      Future<void> pump(PresetCompatibility service) async {
        await tester.pumpWidget(
          MaterialApp(
            home: PresetCompatibilityScope(
              compatibility: service,
              child: Scaffold(body: notice),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(first);
      expect(find.text('对话记录始终保留，不受原文开关或生成时机限制。'), findsOneWidget);
      await pump(next);
      expect(find.text('原文件的上下文上限无效，未采用；请修正后重新导入。'), findsOneWidget);
      expect(first.inspections, 1);
      expect(next.inspections, 1);
    },
  );
}
