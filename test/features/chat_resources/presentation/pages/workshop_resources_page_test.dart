// 验证工坊资源页的新建、编辑、原子导入、默认、搜索与副本草稿。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/presentation/pages/preset_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/regex_rule_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/quick_phrase_editor.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/preset_fixtures.dart';

MemoryResourceCatalogRepository _with(List<Preset> presets) =>
    MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(revision: 1, presets: presets),
    );

Worldbook _town({int revision = 0}) => Worldbook(
  id: 'town',
  name: '小镇',
  revision: revision,
  entries: [
    WorldbookEntry(id: 'tea', keys: const ['茶馆'], content: '彻夜不关。'),
    WorldbookEntry(
      id: 'rain',
      content: '常年下雨。',
      constant: true,
      enabled: false,
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  MemoryResourceCatalogRepository repository, {
  ResourceKind kind = ResourceKind.preset,
  Future<List<CatalogResource>> Function()? onImport,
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
        onImport: onImport,
        regexMatcher: InlineRegexMatcher(),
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

Future<void> _confirmImport(WidgetTester tester) async {
  expect(find.text('作为新资源追加，不改变默认或会话选择。'), findsOneWidget);
  await tester.tap(find.widgetWithText(FilledButton, '确认导入'));
  await tester.pumpAndSettle();
}

void main() {
  for (final kind in ResourceKind.values) {
    testWidgets('${kind.name} duplication stays a draft until saved', (
      tester,
    ) async {
      final CatalogResource source = switch (kind) {
        ResourceKind.preset => presetWithMain(
          'source', '正文', name: '原件', revision: 1,
        ),
        ResourceKind.worldbook => _town(revision: 1).copyWith(name: '原件'),
        ResourceKind.regex => RegexRule(
          id: 'source', name: '原件', revision: 1,
          pattern: '/(cat)/gi', replacement: r'$1 {{match}}',
          trimStrings: const ['a\nb', ' ', ' '],
          placements: const [RegexPlacement.worldInfo, RegexPlacement.userInput],
          scope: RegexScope.displayAndPrompt,
          enabled: false, runOnEdit: true, literalReplacement: true,
          macroMode: RegexMacroMode.escaped, minDepth: 2, maxDepth: 9,
        ),
        ResourceKind.quickPhrase => const QuickPhrase(
          id: 'source', name: '原件', revision: 1,
          actionName: ' 动作 ', text: ' 原文\n',
        ),
      };
      final snapshot = ResourceCatalogSnapshot(
        revision: 1,
        defaultPresetId: source is Preset ? source.id : null,
        presets: [if (source is Preset) source],
        worldbooks: [if (source is Worldbook) source],
        regexRules: [if (source is RegexRule) source],
        quickPhrases: [if (source is QuickPhrase) source],
      );
      final repository = MemoryResourceCatalogRepository(snapshot);
      await _pump(tester, repository, kind: kind);

      CatalogResource openedDraft() => switch (kind) {
        ResourceKind.preset => tester.widget<PresetEditorPage>(
          find.byType(PresetEditorPage),
        ).preset!,
        ResourceKind.worldbook => tester.widget<WorldbookEditorPage>(
          find.byType(WorldbookEditorPage),
        ).worldbook!,
        ResourceKind.regex => tester.widget<RegexRuleEditorPage>(
          find.byType(RegexRuleEditorPage),
        ).rule!,
        ResourceKind.quickPhrase => tester.widget<QuickPhraseEditor>(
          find.byType(QuickPhraseEditor),
        ).phrase!,
      };

      await _menu(tester, '原件', '复制为新资源');
      final cancelled = openedDraft();
      expect(cancelled.id, isNot(source.id));
      expect(cancelled.revision, 0);
      expect(cancelled.name, '原件 副本');
      expect(repository.saves, 0);
      await tester.enterText(find.byType(TextFormField).first, '放弃的草稿');
      if (kind == ResourceKind.quickPhrase) {
        await tester.tap(find.widgetWithText(TextButton, '取消'));
      } else {
        await tester.pageBack();
      }
      await tester.pumpAndSettle();
      expect(repository.catalog, same(snapshot));
      expect(repository.saves, 0);

      await _menu(tester, '原件', '复制为新资源');
      final draft = openedDraft();
      expect(draft.id, isNot(cancelled.id));
      final saveButton = kind == ResourceKind.quickPhrase
          ? find.widgetWithText(FilledButton, '保存')
          : find.widgetWithText(TextButton, '保存');
      repository.saveFailure = ResourceCatalogIssue.save;
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(openedDraft(), same(draft));
      expect(repository.catalog, same(snapshot));
      expect(find.text('无法写入资源，草稿已保留。'), findsWidgets);

      repository.saveFailure = null;
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      final resources = repository.catalog.resources(kind);
      expect(resources, hasLength(2));
      expect(resources.first, same(source));
      final saved = resources.last;
      expect(saved.id, draft.id);
      expect(saved.revision, 2);
      expect(repository.catalog.defaultPresetId, snapshot.defaultPresetId);
      switch (draft) {
        case Preset():
          expect(saved, draft.withRevision(2));
          final original = source as Preset;
          expect(draft.prompts.map((prompt) => prompt.id).toSet().intersection(
            original.prompts.map((prompt) => prompt.id).toSet(),
          ), isEmpty);
        case Worldbook():
          expect(saved, draft.withRevision(2));
          final original = source as Worldbook;
          for (var index = 0; index < draft.entries.length; index++) {
            expect(draft.entries[index].id, isNot(original.entries[index].id));
          }
        case RegexRule():
          expect(saved, draft.withRevision(2));
        case QuickPhrase():
          final phrase = saved as QuickPhrase;
          expect(phrase.actionName, draft.actionName);
          expect(phrase.text, draft.text);
      }
    });
  }

  testWidgets('search filters locally, clears and retains full-list limits', (
    tester,
  ) async {
    final repository = _with([
      for (var index = 0; index < ResourceCatalogLimits.resourcesPerKind; index++)
        presetWithMain('preset$index', index == 0 ? 'Needle' : '其他',
            name: '预设 $index', revision: 1),
    ]);
    await _pump(tester, repository);
    final search = find.byKey(const Key('workshop-resource-search'));
    await tester.enterText(search, ' NEEDLE ');
    await tester.pumpAndSettle();
    expect(find.text('预设 0'), findsOneWidget);
    expect(find.text('预设 1'), findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '新建'))
        .onPressed, isNull);
    await tester.tap(find.byTooltip('预设 0操作'));
    await tester.pumpAndSettle();
    expect(tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, '复制为新资源'),
    ).enabled, isFalse);
    await tester.tap(find.text('编辑').last);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(search, 'missing');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的资源'), findsOneWidget);
    expect(find.text('还没有预设'), findsNothing);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('预设 0'), findsOneWidget);
    expect(find.text('预设 1'), findsOneWidget);
    expect(repository.loads, 1);
    expect(repository.saves, 0);
  });

  testWidgets('the first preset is created on its own page', (tester) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(tester, repository, onImport: () async => const []);

    expect(find.text('还没有预设'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '导入预设文件'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsOneWidget);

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
    await _pump(tester, repository, onImport: () async => [imported]);

    // With presets listed, importing moves to the top bar.
    expect(find.widgetWithText(TextButton, '导入预设文件'), findsNothing);
    await tester.tap(find.byTooltip('导入预设文件'));
    await tester.pumpAndSettle();
    await _confirmImport(tester);

    expect(find.text('Roleplay v2'), findsOneWidget);
    expect(repository.catalog.presets.map((p) => p.id), ['a', 'imported']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a file that is no preset says so and saves nothing', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    var issue = ResourceImportIssue.unrecognized;
    await _pump(
      tester,
      repository,
      onImport: () async => throw ResourceImportException(issue),
    );

    for (final (next, message) in [
      (ResourceImportIssue.unrecognized, '不是可识别的预设文件。'),
      (ResourceImportIssue.unreadable, '无法读取这个文件。'),
      (ResourceImportIssue.tooLarge, '预设内容超出限制。'),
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
    final picked = Completer<List<CatalogResource>>();
    await _pump(tester, repository, onImport: () => picked.future);

    await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
    await tester.pump();
    picked.complete(const []);
    await tester.pumpAndSettle();

    expect(repository.saves, 0);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('cancelling the import preview writes nothing', (tester) async {
    final repository = MemoryResourceCatalogRepository();
    final original = repository.catalog;
    await _pump(
      tester,
      repository,
      onImport: () async => [newPresetDraft(id: 'imported', name: '导入')],
    );

    await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '确认导入'), findsOneWidget);
    expect(repository.saves, 0);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();

    expect(repository.catalog, same(original));
    expect(repository.saves, 0);
    expect(find.text('还没有预设'), findsOneWidget);
  });

  testWidgets('a failed import retains its preview for retry', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository()
      ..saveFailure = ResourceCatalogIssue.save;
    await _pump(
      tester,
      repository,
      onImport: () async => [newPresetDraft(id: 'imported', name: '导入')],
    );

    await tester.tap(find.widgetWithText(TextButton, '导入预设文件'));
    await tester.pumpAndSettle();
    await _confirmImport(tester);

    expect(repository.catalog.presets, isEmpty);
    expect(find.text('无法导入，预览已保留，请重试。'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '确认导入'), findsOneWidget);
    repository.saveFailure = null;
    await _confirmImport(tester);
    expect(repository.catalog.presets.single.id, 'imported');
    expect(repository.catalog.presets.single.revision, 1);
    expect(repository.catalog.revision, 1);
    expect(repository.saves, 2);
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
    expect(find.text('全局默认'), findsOneWidget);
    expect(find.text('启用 6 / 6 条提示词'), findsOneWidget);

    await _menu(tester, '甲', '设为全局默认');
    expect(repository.catalog.defaultPresetId, 'a');
    expect(find.text('全局默认'), findsOneWidget);
    expect(find.text('启用 10 / 10 条提示词'), findsOneWidget);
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

  testWidgets('a worldbook is created and edited on its own page', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(tester, repository, kind: ResourceKind.worldbook);

    expect(find.text('还没有世界书'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEditorPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('worldbook-name')), '小镇');
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byType(WorldbookEditorPage), findsNothing);
    expect(find.text('启用 0 / 0 个词条'), findsOneWidget);
    expect(repository.catalog.worldbooks.single.revision, 1);

    await tester.tap(find.text('小镇'));
    await tester.pumpAndSettle();
    expect(find.text('编辑世界书'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('worldbook-name')), '旧镇');
    repository.saveFailure = ResourceCatalogIssue.conflict;
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(repository.catalog.worldbooks.single.name, '小镇');
  });

  testWidgets('an imported worldbook joins the list', (tester) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(
      tester,
      repository,
      kind: ResourceKind.worldbook,
      onImport: () async => [_town()],
    );

    await tester.tap(find.widgetWithText(TextButton, '导入世界书文件'));
    await tester.pumpAndSettle();
    await _confirmImport(tester);

    expect(find.text('小镇'), findsOneWidget);
    expect(find.text('启用 1 / 2 个词条'), findsOneWidget);
    expect(repository.catalog.worldbooks.single.entries, _town().entries);
    // With worldbooks listed, importing moves to the top bar.
    expect(find.byTooltip('导入世界书文件'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a file that is no worldbook says so in its own words', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    CatalogResource? picked;
    var issue = ResourceImportIssue.unrecognized;
    await _pump(
      tester,
      repository,
      kind: ResourceKind.worldbook,
      onImport: () async => [picked ?? (throw ResourceImportException(issue))],
    );

    for (final (next, message) in [
      (ResourceImportIssue.unrecognized, '不是可识别的世界书文件。'),
      (ResourceImportIssue.tooLarge, '世界书内容超出限制。'),
    ]) {
      issue = next;
      await tester.tap(find.widgetWithText(TextButton, '导入世界书文件'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SnackBar, message), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(WorkshopResourcesPage)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }

    // A resource of another kind is not put on this list.
    picked = newPresetDraft(id: 'preset', name: '预设');
    await tester.tap(find.widgetWithText(TextButton, '导入世界书文件'));
    await tester.pumpAndSettle();
    expect(repository.saves, 0);
    expect(find.text('还没有世界书'), findsOneWidget);
  });

  testWidgets('a rule is written on its own page and listed by what it does', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(tester, repository, kind: ResourceKind.regex);

    expect(find.text('还没有正则'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(RegexRuleEditorPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('regex-name')), '去掉思考');
    await tester.enterText(
      find.byKey(const Key('regex-pattern')),
      '/<think>.*?</think>/gs',
    );
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byType(RegexRuleEditorPage), findsNothing);
    expect(find.text('去掉思考'), findsOneWidget);
    expect(find.text('仅显示 · 角色回复'), findsOneWidget);
    expect(find.text('/<think>.*?</think>/gs'), findsOneWidget);
    final rule = repository.catalog.regexRules.single;
    expect(rule.scope, RegexScope.display);
    expect(rule.placements, [RegexPlacement.aiOutput]);
    expect(rule.revision, 1);

    await tester.tap(find.text('去掉思考'));
    await tester.pumpAndSettle();
    expect(find.text('编辑正则'), findsOneWidget);
    repository.saveFailure = ResourceCatalogIssue.conflict;
    await tester.enterText(find.byKey(const Key('regex-name')), '改名');
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.byType(RegexRuleEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(repository.catalog.regexRules.single.name, '去掉思考');
  });

  testWidgets('an oversized rule selection writes only after it fits', (
    tester,
  ) async {
    final existingCount = ResourceCatalogLimits.resourcesPerKind - 2;
    RegexRule rule(int index) => RegexRule(
      id: 'r$index',
      name: '规则 $index',
      pattern: 'a',
      replacement: '',
      enabled: true,
    );
    final repository = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        revision: 1,
        regexRules: [
          for (var index = 0; index < existingCount; index++) rule(index).withRevision(1),
        ],
      ),
    );
    await _pump(
      tester,
      repository,
      kind: ResourceKind.regex,
      onImport: () async => [
        for (var index = existingCount; index < existingCount + 5; index++) rule(index),
      ],
    );

    await tester.tap(find.byTooltip('导入正则文件'));
    await tester.pumpAndSettle();

    final original = repository.catalog;
    await _confirmImport(tester);
    expect(find.text('所选资源超过剩余容量，请减少选择。'), findsOneWidget);
    expect(repository.saves, 0);
    expect(repository.catalog, same(original));

    final choices = find.byType(CheckboxListTile);
    expect(choices, findsNWidgets(5));
    for (var index = 2; index < 5; index++) {
      await tester.tap(choices.at(index));
    }
    await tester.pumpAndSettle();
    await _confirmImport(tester);

    expect(repository.catalog.regexRules.map((rule) => rule.id).skip(existingCount), [
      'r$existingCount',
      'r${existingCount + 1}',
    ]);
    expect(repository.catalog.regexRules, hasLength(ResourceCatalogLimits.resourcesPerKind));
    expect(repository.catalog.revision, 2);
    expect(repository.catalog.regexRules.take(existingCount), original.regexRules);
    for (final imported in repository.catalog.regexRules.skip(existingCount)) {
      expect(imported.revision, 2);
      expect(imported.enabled, isFalse);
    }
    expect(repository.saves, 1);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('quick phrases keep the dialog without a file picker', (
    tester,
  ) async {
    final repository = MemoryResourceCatalogRepository();
    await _pump(tester, repository, kind: ResourceKind.quickPhrase);

    expect(find.text('还没有快捷短语'), findsOneWidget);
    expect(find.text('导入快捷短语文件'), findsNothing);
    expect(find.byTooltip('导入快捷短语文件'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickPhraseEditor), findsOneWidget);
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
