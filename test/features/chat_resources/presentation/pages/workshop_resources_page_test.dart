// 验证工坊资源页：预设的新建、编辑、导入与全局默认，以及其余资源仍用对话框编辑。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_import.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/presentation/pages/preset_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/resource_editor.dart';

import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/preset_fixtures.dart';

MemoryResourceCatalogRepository _with(List<Preset> presets) =>
    MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(revision: 1, presets: presets),
    );

Future<void> _pump(
  WidgetTester tester,
  MemoryResourceCatalogRepository repository, {
  ResourceKind kind = ResourceKind.preset,
  Future<Preset?> Function()? onImportPreset,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: WorkshopResourcesPage(
        kind: kind,
        repository: repository,
        onImportPreset: onImportPreset,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String name, String action) async {
  await tester.tap(find.byTooltip('$name操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the first preset is created on its own page', (tester) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(tester, repository, onImportPreset: () async => null);

    expect(find.text('还没有预设'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '导入预设文件'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsOneWidget);
    expect(find.byType(ResourceEditor), findsNothing);

    await tester.enterText(find.byKey(const Key('preset-name')), '细致叙事');
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byType(PresetEditorPage), findsNothing);
    expect(find.text('细致叙事'), findsOneWidget);
    expect(find.text('启用 10 / 10 条提示词'), findsOneWidget);
    final preset = repository.catalog.presets.single;
    expect(preset.prompts, standardPresetPrompts());
    expect(preset.revision, 1);
    // Saving is silent: the list itself is the feedback.
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('tapping a preset edits it and a conflict keeps the draft', (
    tester,
  ) async {
    final repository = _with([
      presetWithMain('a', '主', name: '甲', revision: 1),
    ]);
    await _pump(tester, repository);

    await tester.tap(find.text('甲'));
    await tester.pumpAndSettle();
    expect(find.text('编辑预设'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('preset-name')), '乙');
    repository.saveFailure = ResourceCatalogIssue.conflict;
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byType(PresetEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(repository.catalog.presets.single.name, '甲');

    // The draft is still there to save once the write goes through.
    repository.saveFailure = null;
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsNothing);
    expect(find.text('乙'), findsOneWidget);
    expect(repository.catalog.presets.single.revision, 2);
  });

  testWidgets('an imported preset joins the list', (tester) async {
    final repository = _with([
      presetWithMain('a', '主', name: '甲', revision: 1),
    ]);
    final imported = newPresetDraft(id: 'imported', name: 'Roleplay v2');
    await _pump(tester, repository, onImportPreset: () async => imported);

    // With presets listed, importing moves to the top bar.
    expect(find.widgetWithText(TextButton, '导入预设文件'), findsNothing);
    await tester.tap(find.byTooltip('导入预设文件'));
    await tester.pumpAndSettle();

    expect(find.text('Roleplay v2'), findsOneWidget);
    expect(repository.catalog.presets.map((p) => p.id), ['a', 'imported']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a file that is no preset says so and saves nothing', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    var issue = PresetImportIssue.notPreset;
    await _pump(
      tester,
      repository,
      onImportPreset: () async => throw PresetImportException(issue),
    );

    for (final (next, message) in [
      (PresetImportIssue.notPreset, '不是可识别的预设文件。'),
      (PresetImportIssue.unreadable, '无法读取这个文件。'),
      (PresetImportIssue.tooLarge, '预设内容超出限制。'),
    ]) {
      issue = next;
      await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SnackBar, message), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(WorkshopResourcesPage)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
    expect(repository.saves, 0);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('choosing no file changes nothing', (tester) async {
    final repository = MemoryResourceCatalogRepository();
    final picked = Completer<Preset?>();
    await _pump(tester, repository, onImportPreset: () => picked.future);

    await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
    await tester.pump();
    picked.complete(null);
    await tester.pumpAndSettle();

    expect(repository.saves, 0);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('an import that cannot be written offers to read again', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository()
      ..saveFailure = ResourceCatalogIssue.save;
    await _pump(
      tester,
      repository,
      onImportPreset: () async => newPresetDraft(id: 'imported', name: '导入'),
    );

    await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
    await tester.pumpAndSettle();

    expect(repository.catalog.presets, isEmpty);
    expect(find.widgetWithText(TextButton, '重新读取'), findsOneWidget);
    repository.saveFailure = null;
    await tester.tap(find.widgetWithText(TextButton, '重新读取'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '重新读取'), findsNothing);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('one preset at a time is the global default', (tester) async {
    final repository = _with([
      presetWithMain('a', '主', name: '甲', revision: 1),
      presetWithMain(
        'b',
        '主',
        name: '乙',
        revision: 1,
      ).copyWith(prompts: standardPresetPrompts().skip(4).toList()),
    ]);
    await _pump(tester, repository);

    expect(find.text('启用 10 / 10 条提示词'), findsOneWidget);
    expect(find.text('启用 6 / 6 条提示词'), findsOneWidget);
    await _menu(tester, '乙', '设为全局默认');
    expect(repository.catalog.defaultPresetId, 'b');
    expect(find.text('全局默认 · 启用 6 / 6 条提示词'), findsOneWidget);

    await _menu(tester, '甲', '设为全局默认');
    expect(repository.catalog.defaultPresetId, 'a');
    expect(find.text('全局默认 · 启用 10 / 10 条提示词'), findsOneWidget);
    expect(find.text('启用 6 / 6 条提示词'), findsOneWidget);

    await _menu(tester, '甲', '取消全局默认');
    expect(repository.catalog.defaultPresetId, isNull);
    expect(find.textContaining('全局默认'), findsNothing);
  });

  testWidgets('deleting the default preset clears the default', (tester) async {
    final repository = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        revision: 1,
        defaultPresetId: 'a',
        presets: [presetWithMain('a', '主', name: '甲', revision: 1)],
      ),
    );
    await _pump(tester, repository);

    await _menu(tester, '甲', '删除');
    expect(find.text('删除“甲”？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(repository.saves, 0);

    await _menu(tester, '甲', '删除');
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(repository.catalog.presets, isEmpty);
    expect(repository.catalog.defaultPresetId, isNull);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('other resources keep the dialog and have nothing to import', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(
      tester,
      repository,
      kind: ResourceKind.quickPhrase,
      onImportPreset: () async => fail('not a preset list'),
    );

    expect(find.text('还没有快捷短语'), findsOneWidget);
    expect(find.text('导入预设文件'), findsNothing);
    expect(find.byTooltip('导入预设文件'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(ResourceEditor), findsOneWidget);
    expect(find.text('新建快捷短语'), findsOneWidget);
    expect(find.byType(PresetEditorPage), findsNothing);
  });

  testWidgets('without a file picker presets are only created by hand', (
    tester,
  ) async {
    await _pump(tester, MemoryResourceCatalogRepository());

    expect(find.widgetWithText(FilledButton, '新建'), findsOneWidget);
    expect(find.text('导入预设文件'), findsNothing);
    expect(find.byTooltip('导入预设文件'), findsNothing);
  });
}
