// 验证角色库页面的导入刷新、角色筛选选择与头像查看交互。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_organization.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/library/presentation/widgets/library_character_tile.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';

void main() {
  testWidgets(
    'organizing does not select a card; favorites survive reopening',
    (tester) async {
      final repository = MemoryCharacterRepository();
      var selections = 0;
      await _pumpPage(
        tester,
        size: const Size(360, 800),
        repository: repository,
        onImport: () async => null,
        onSelect: (_) => selections++,
        onOpenSettings: () {},
      );
      final favorite = find.byTooltip('收藏林渡');
      await tester.ensureVisible(favorite);
      await tester.tap(favorite);
      await _pump(tester);
      expect(repository.organization['lin-du']!.isFavorite, isTrue);
      expect(selections, 0);
      expect(find.byTooltip('取消收藏林渡'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumpPage(
        tester,
        size: const Size(360, 800),
        repository: repository,
        onImport: () async => null,
        onSelect: (_) => selections++,
        onOpenSettings: () {},
      );
      expect(find.byTooltip('取消收藏林渡'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '收藏'), findsNothing);
      final remove = find.byTooltip('取消收藏林渡');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await _pump(tester);
      expect(find.byTooltip('收藏林渡'), findsOneWidget);
      expect(repository.organization['lin-du']!.isFavorite, isFalse);
      expect(selections, 0);
    },
  );

  testWidgets(
    'tag dialog preserves input after failure and filters local tags',
    (tester) async {
      final repository = MemoryCharacterRepository()
        ..failOrganizationSave = true;
      var selections = 0;
      await _pumpPage(
        tester,
        size: const Size(320, 640),
        repository: repository,
        onImport: () async => null,
        onSelect: (_) => selections++,
        onOpenSettings: () {},
      );
      final menu = find.descendant(
        of: find.byType(LibraryCharacterTile),
        matching: find.byTooltip('林渡的更多操作'),
      );
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          matching: find.text('标签'),
        ),
      );
      await tester.pumpAndSettle();
      final input = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '本地标签',
      );
      expect(find.text('渡口 · 日常 · 轻悬疑'), findsOneWidget);
      await tester.enterText(input, 'x' * 41);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await _pump(tester);
      expect(find.textContaining('最多 20 个标签'), findsOneWidget);
      expect(repository.organization, isEmpty);
      await tester.enterText(input, '  自定义分类  \nCUSTOM\ncustom');
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await _pump(tester);
      expect(find.text('无法保存标签，请重试。'), findsOneWidget);
      expect(
        tester.widget<TextField>(input).controller!.text,
        contains('自定义分类'),
      );
      repository.failOrganizationSave = false;
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(repository.organization['lin-du']!.tags, ['自定义分类', 'CUSTOM']);
      expect(selections, 0);
      final tagFilter = find.byTooltip('筛选标签');
      await tester.ensureVisible(tagFilter);
      await tester.tap(tagFilter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, '自定义分类'));
      await tester.pumpAndSettle();
      expect(find.text('林渡'), findsOneWidget);
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), '没有匹配');
      await _pump(tester);
      await tester.ensureVisible(find.text('重置筛选'));
      await tester.tap(find.text('重置筛选'));
      await _pump(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('林渡'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'source and sort menus update the local library without selecting cards',
    (tester) async {
      final repository = MemoryCharacterRepository();
      final zulu = (await repository.saveImport(
        decodeCharacterFile(cardDocument(name: 'Zulu')),
      )).card;
      final alpha = (await repository.saveImport(
        decodeCharacterFile(cardDocument(name: 'Alpha')),
      )).card;
      repository.organization['lin-du'] = CharacterOrganization(
        isFavorite: true,
      );
      var selections = 0;
      await _pumpPage(
        tester,
        size: const Size(360, 800),
        repository: repository,
        onImport: () async => null,
        onSelect: (_) => selections++,
        onOpenSettings: () {},
      );
      String firstCardId() => tester
          .widget<LibraryCharacterTile>(find.byType(LibraryCharacterTile).first)
          .card
          .id;
      expect(firstCardId(), zulu.id);
      await tester.ensureVisible(find.byTooltip('角色排序'));
      await tester.tap(find.byTooltip('角色排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('名称排序'));
      await tester.pumpAndSettle();
      expect(firstCardId(), alpha.id);
      await tester.ensureVisible(find.byTooltip('角色排序'));
      await tester.tap(find.byTooltip('角色排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏优先'));
      await tester.pumpAndSettle();
      expect(firstCardId(), 'lin-du');
      await tester.ensureVisible(find.byTooltip('筛选来源'));
      await tester.tap(find.byTooltip('筛选来源'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(PopupMenuItem<String>, '测试'), findsNothing);
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, '已导入'));
      await tester.pumpAndSettle();
      expect(firstCardId(), alpha.id);
      expect(find.text('2 / 3 个角色'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('筛选来源'));
      await tester.tap(find.byTooltip('筛选来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, '内置'));
      await tester.pumpAndSettle();
      expect(firstCardId(), 'lin-du');
      expect(find.text('1 / 3 个角色'), findsOneWidget);
      await tester.tap(find.text('重置筛选'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3 个角色'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('角色排序'));
      await tester.tap(find.byTooltip('角色排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('名称排序'));
      await tester.pumpAndSettle();
      expect(find.text('重置筛选'), findsOneWidget);
      expect(firstCardId(), alpha.id);
      await tester.tap(find.text('重置筛选'));
      await tester.pumpAndSettle();
      expect(firstCardId(), zulu.id);
      expect(find.text('重置筛选'), findsNothing);
      expect(selections, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'organization load and save failures expose recovery without hiding cards',
    (tester) async {
      final repository = MemoryCharacterRepository()
        ..failOrganizationLoad = true;
      await _pumpPage(
        tester,
        size: const Size(360, 800),
        repository: repository,
        onImport: () async => null,
        onSelect: (_) {},
        onOpenSettings: () {},
      );
      expect(find.text('无法加载收藏与本地标签'), findsOneWidget);
      expect(find.text('林渡'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '收藏林渡',
              ),
            )
            .onPressed,
        isNull,
      );
      repository.failOrganizationLoad = false;
      repository.failOrganizationSave = true;
      await tester.tap(find.byTooltip('重新加载角色'));
      await _pump(tester);
      expect(find.text('无法加载收藏与本地标签'), findsNothing);
      await tester.ensureVisible(find.byTooltip('收藏林渡'));
      await tester.tap(find.byTooltip('收藏林渡'));
      await _pump(tester);
      expect(find.text('无法更新收藏，请重试。'), findsOneWidget);
      repository.failOrganizationSave = false;
      await tester.tap(find.text('重试'));
      await _pump(tester);
      expect(repository.organization['lin-du']!.isFavorite, isTrue);
    },
  );

  testWidgets(
    'organization filters and tag editor fit narrow screens at 2x text',
    (tester) async {
      final repository = MemoryCharacterRepository();
      repository.organization['lin-du'] = CharacterOrganization(
        isFavorite: true,
        tags: ['自定义'],
      );
      await _pumpPage(
        tester,
        size: const Size(320, 640),
        textScale: 2,
        repository: repository,
        onImport: () async => null,
        onSelect: (_) {},
        onOpenSettings: () {},
      );
      await tester.ensureVisible(find.byTooltip('筛选来源'));
      await tester.tap(find.byTooltip('筛选来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, '已导入'));
      await tester.pumpAndSettle();
      expect(find.text('没有找到符合条件的角色'), findsOneWidget);
      await tester.ensureVisible(find.text('重置筛选'));
      await tester.tap(find.text('重置筛选'));
      await _pump(tester);
      final menu = find.descendant(
        of: find.byType(LibraryCharacterTile),
        matching: find.byTooltip('林渡的更多操作'),
      );
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          matching: find.text('标签'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('取消'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('角色首页只通过显式回调请求导入角色卡与打开设置', (tester) async {
    var importRequests = 0;
    var settingsRequests = 0;

    await _pumpContent(
      tester,
      LibraryPage(
        onImport: () async {
          importRequests++;
          return null;
        },
        onSelect: (_) {},
        onOpenSettings: () => settingsRequests++,
      ),
    );

    expect(find.text('林渡'), findsOneWidget);
    final importAction = find.byTooltip('导入角色卡');
    await tester.ensureVisible(importAction);
    await _pumpUi(tester);
    expect(
      tester.getSemantics(importAction),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    await tester.tap(importAction);
    await _pumpUi(tester);
    expect(importRequests, 1);
    expect(settingsRequests, 0);

    final settingsAction = find.byTooltip('设置');
    await tester.ensureVisible(settingsAction);
    await _pumpUi(tester);
    await tester.tap(settingsAction);
    await _pumpUi(tester);
    expect(importRequests, 1);
    expect(settingsRequests, 1);
    expect(find.byTooltip('导入角色卡（预览）'), findsNothing);
  });

  testWidgets(
    'import refreshes the library and opening the image does not select the card',
    (tester) async {
      final draft = decodeCharacterFile(cardPng());
      final directory = Directory.systemTemp.createTempSync(
        'nyx-library-test-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final portrait = File.fromUri(directory.uri.resolve('portrait.png'))
        ..writeAsBytesSync(draft.portraitBytes!);
      final repository = MemoryCharacterRepository()
        ..portraitPath = portrait.path;
      CharacterCard? selected;
      await _pumpPage(
        tester,
        size: const Size(320, 640),
        repository: repository,
        onImport: () => repository.saveImport(draft),
        onSelect: (card) => selected = card,
        onOpenSettings: () {},
      );

      final name = find.text(draft.card.name);
      final import = find.byTooltip('导入角色卡');
      expect(name, findsNothing);
      await tester.tap(import);
      await _pump(tester);
      expect(name, findsOneWidget);
      expect(selected, isNull);

      final thumbnail = find.byTooltip('查看测试角色的原图');
      final picture = find.ancestor(
        of: thumbnail,
        matching: find.byType(CharacterPortrait),
      );
      expect(tester.widget<CharacterPortrait>(picture).image, isA<FileImage>());
      await tester.tap(thumbnail);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(selected, isNull);
      await tester.tap(find.byTooltip('关闭原图'));
      await tester.pumpAndSettle();

      for (final (label, visible) in [
        ('V3 角色卡', true),
        ('V2 角色卡', false),
        ('含世界书', true),
        ('全部类型', true),
      ]) {
        final filterMenu = find.byTooltip('筛选类型');
        await tester.ensureVisible(filterMenu);
        await tester.tap(filterMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(PopupMenuItem<LibraryFilter>, label));
        await _pump(tester);
        expect(name, visible ? findsOneWidget : findsNothing);
      }
      await tester.tap(import);
      await _pump(tester);
      expect(name, findsOneWidget);
      expect(repository.cards, hasLength(1));
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(selected, isNull);
      await tester.tap(find.widgetWithText(FilledButton, '开始新对话'));
      await tester.pumpAndSettle();
      expect(selected?.id, draft.card.id);
      expect(tester.takeException(), isNull);
    },
  );

  for (final viewport in const [Size(320, 640), Size(360, 800)]) {
    group(
      'LibraryPage ${viewport.width.toInt()}x${viewport.height.toInt()}',
      () {
        testWidgets('pushed page reports callbacks, search and clear work', (
          tester,
        ) async {
          var imports = 0;
          var settings = 0;
          CharacterCard? selected;
          await _pumpPage(
            tester,
            size: viewport,
            onImport: () async {
              imports++;
              return null;
            },
            onSelect: (card) => selected = card,
            onOpenSettings: () => settings++,
          );

          expect(find.byType(AppBar), findsOneWidget);
          final appBar = tester.widget<AppBar>(find.byType(AppBar));
          expect((appBar.title! as Text).data, '角色');
          expect(
            appBar.leading,
            isNull,
            reason: 'host supplies the back button',
          );
          expect(find.text('Nyx'), findsNothing);
          expect(find.text('林渡'), findsOneWidget);
          expect(find.byTooltip('设置'), findsOneWidget);
          expect(find.byTooltip('清空搜索'), findsNothing);

          final field = find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.hintText == '搜索角色',
          );
          await tester.enterText(field, '不存在的标签');
          await _pump(tester);
          expect(find.text('没有找到符合条件的角色'), findsOneWidget);
          await tester.tap(find.byTooltip('清空搜索'));
          await _pump(tester);
          expect(tester.widget<TextField>(field).controller!.text, isEmpty);
          expect(find.text('林渡'), findsOneWidget);

          final importAction = find.byTooltip('导入角色卡');
          await tester.ensureVisible(importAction);
          await tester.tap(importAction);
          await _pump(tester);
          expect(imports, 1);
          await tester.tap(find.byTooltip('设置'));
          await _pump(tester);
          expect(settings, 1);
          await tester.tap(find.text('林渡'));
          await _pump(tester);
          expect(selected, isNull);
          await tester.tap(find.widgetWithText(FilledButton, '开始新对话'));
          await _pump(tester);
          expect(selected?.id, 'lin-du');
          expect(tester.takeException(), isNull);
        });

        testWidgets('filters and empty state remain scrollable at 2x text', (
          tester,
        ) async {
          await _pumpPage(
            tester,
            size: viewport,
            textScale: 2,
            onImport: () async => null,
            onSelect: (_) {},
            onOpenSettings: () {},
          );

          for (final label in ['全部类型', 'V3 角色卡', 'V2 角色卡', '含世界书']) {
            final filterMenu = find.byTooltip('筛选类型');
            expect(filterMenu, findsOneWidget);
            await tester.ensureVisible(filterMenu);
            await _pump(tester);
            await tester.tap(filterMenu);
            await tester.pumpAndSettle();
            await tester.tap(
              find.widgetWithText(PopupMenuItem<LibraryFilter>, label),
            );
            await _pump(tester);
            if (label == '全部类型') {
              expect(find.text('林渡'), findsOneWidget);
            } else {
              expect(find.text('林渡'), findsNothing);
            }
          }
          expect(find.text('没有找到符合条件的角色'), findsOneWidget);
          expect(find.textContaining('虚构'), findsNothing);
          expect(tester.takeException(), isNull);
        });
      },
    );
  }
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required Size size,
  required Future<SavedCharacter?> Function() onImport,
  required ValueChanged<CharacterCard> onSelect,
  required VoidCallback onOpenSettings,
  double textScale = 1,
  CharacterRepository? repository,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  await tester.pumpWidget(
    MaterialApp(
      home: LibraryPage(
        onImport: onImport,
        onSelect: onSelect,
        onOpenSettings: onOpenSettings,
        repository: repository,
      ),
    ),
  );
  await _pump(tester);
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _pumpContent(WidgetTester tester, Widget content) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(body: SafeArea(child: content)),
    ),
  );
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
