// 验证角色库页面的导入刷新、角色筛选选择与头像查看交互。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';

void main() {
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
    final importAction = find.widgetWithText(TextButton, '导入角色卡');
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
      final import = find.widgetWithText(TextButton, '导入角色卡');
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
        ('全部', true),
      ]) {
        final tab = find.widgetWithText(ChoiceChip, label);
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await _pump(tester);
        expect(name, visible ? findsOneWidget : findsNothing);
      }
      await tester.tap(import);
      await _pump(tester);
      expect(name, findsOneWidget);
      expect(repository.cards, hasLength(1));
      await tester.tap(name);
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

          final importAction = find.widgetWithText(TextButton, '导入角色卡');
          await tester.ensureVisible(importAction);
          await tester.tap(importAction);
          await _pump(tester);
          expect(imports, 1);
          await tester.tap(find.byTooltip('设置'));
          await _pump(tester);
          expect(settings, 1);
          await tester.tap(
            find.ancestor(of: find.text('林渡'), matching: find.byType(Card)),
          );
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

          for (final label in ['全部', 'V3 角色卡', 'V2 角色卡', '含世界书']) {
            final tab = find.widgetWithText(ChoiceChip, label);
            expect(tab, findsOneWidget);
            await tester.ensureVisible(tab);
            await _pump(tester);
            await tester.tap(tab);
            await _pump(tester);
            expect(tester.widget<ChoiceChip>(tab).selected, isTrue);
            if (label == '全部') {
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
