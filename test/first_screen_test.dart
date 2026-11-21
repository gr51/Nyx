import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yetan/main.dart';

const _importPreviewMessage = '首屏预览，文件导入下一步接入';

void main() {
  const viewports = <String, Size>{
    '手机 360x800': Size(360, 800),
    '紧凑手机 320x640': Size(320, 640),
    '桌面 1440x900': Size(1440, 900),
  };

  for (final viewport in viewports.entries) {
    group(viewport.key, () {
      testWidgets('首屏显示角色库、空态和搜索框且无布局异常', (tester) async {
        await _pumpApp(tester, size: viewport.value);

        _expectLibraryEmptyState();
        expect(_searchField(), findsOneWidget);
        expect(find.text('没有找到相关角色'), findsNothing);
        expect(find.text(_importPreviewMessage), findsNothing);
      });

      testWidgets('搜索非空时显示无匹配，清空后恢复角色空态', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        _expectLibraryEmptyState();

        await tester.enterText(_searchField(), '林间旅人');
        await _pumpUi(tester);

        expect(find.text('没有找到相关角色'), findsOneWidget);
        expect(find.text('还没有角色'), findsNothing);

        await tester.enterText(_searchField(), '');
        await _pumpUi(tester);

        _expectLibraryEmptyState();
        expect(find.text('没有找到相关角色'), findsNothing);
      });

      testWidgets('导入角色卡打开首屏预览提示', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        expect(find.text(_importPreviewMessage), findsNothing);

        final importAction = find.text('导入角色卡').first;
        await tester.ensureVisible(importAction);
        await _pumpUi(tester);
        await tester.tap(importAction);
        await _pumpUi(tester);

        expect(find.text(_importPreviewMessage), findsOneWidget);
      });

      testWidgets('故事导航显示故事空态并可返回角色库', (tester) async {
        await _pumpApp(tester, size: viewport.value);

        await tester.tap(find.text('故事').hitTestable().first);
        await _pumpUi(tester);

        expect(find.text('还没有故事'), findsOneWidget);
        expect(find.text('还没有角色'), findsNothing);

        await tester.tap(find.text('角色').hitTestable().first);
        await _pumpUi(tester);

        _expectLibraryEmptyState();
        expect(find.text('还没有故事'), findsNothing);
      });

      testWidgets('2 倍系统字体下首屏无异常', (tester) async {
        await _pumpApp(tester, size: viewport.value, textScale: 2);

        _expectLibraryEmptyState();
        expect(_searchField(), findsOneWidget);
        expect(find.text('导入角色卡'), findsWidgets);
        expect(find.text('故事').hitTestable(), findsWidgets);
        expect(
          MediaQuery.textScalerOf(tester.element(find.text('还没有角色'))).scale(16),
          32,
        );
      });
    });
  }

  testWidgets('默认使用系统主题并响应系统明暗切换', (tester) async {
    await _pumpApp(tester, size: const Size(360, 800));

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
    expect(_emptyStateBrightness(tester), Brightness.light);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _pumpUi(tester);

    expect(_emptyStateBrightness(tester), Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await _pumpUi(tester);

    expect(_emptyStateBrightness(tester), Brightness.light);
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Size size,
  double textScale = 1,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
  });

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;

  await tester.pumpWidget(const YetanApp());
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  // Bound animation pumping so a blinking cursor or repeating animation cannot
  // keep pumpAndSettle waiting indefinitely.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '首屏渲染与交互不应产生异常或布局溢出');
}

Finder _searchField() => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == '搜索角色',
  description: 'hint 为「搜索角色」的 TextField',
);

void _expectLibraryEmptyState() {
  expect(find.text('角色库'), findsWidgets);
  expect(find.text('还没有角色'), findsOneWidget);
}

Brightness _emptyStateBrightness(WidgetTester tester) =>
    Theme.of(tester.element(find.text('还没有角色'))).brightness;
