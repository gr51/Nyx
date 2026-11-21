import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yetan/app/widgets/night_navigation_bar.dart';
import 'package:yetan/features/library/presentation/pages/library_page.dart';
import 'package:yetan/features/stories/presentation/widgets/story_empty_state.dart';
import 'package:yetan/main.dart';

const _importPreviewMessage = '首屏预览，文件导入下一步接入';
const _importDisclaimer = '文件选择、解析与保存尚未接入，本次预览不会创建角色。';

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  const viewports = <String, Size>{
    '手机 360x800': Size(360, 800),
    '紧凑手机 320x640': Size(320, 640),
  };

  for (final viewport in viewports.entries) {
    group(viewport.key, () {
      testWidgets('默认深色故事空态，三项导航有可操作的选中语义', (tester) async {
        await _pumpApp(tester, size: viewport.value);

        _expectStoryEmptyState();
        _expectSelectedDestination(tester, '故事');
        expect(_themeMode(tester), ThemeMode.dark);
        expect(_brightness(tester), Brightness.dark);
        expect(_searchField(), findsNothing);
        expect(find.text(_importPreviewMessage), findsNothing);
      });

      testWidgets('主操作浏览角色，设置进入我的，底部导航可返回故事', (tester) async {
        await _pumpApp(tester, size: viewport.value);

        await _tap(tester, find.text('浏览角色'));
        _expectCharactersEmptyState();
        _expectSelectedDestination(tester, '角色');
        expect(_searchField(), findsOneWidget);

        await _tap(tester, find.byTooltip('设置'));
        _expectSelectedDestination(tester, '我的');
        expect(find.text('外观'), findsOneWidget);
        expect(find.text('跟随系统'), findsOneWidget);
        expect(_searchField(), findsNothing);

        await _selectDestination(tester, '故事');
        _expectStoryEmptyState();
        _expectSelectedDestination(tester, '故事');

        await _selectDestination(tester, '角色');
        _expectCharactersEmptyState();
        await _selectDestination(tester, '故事');
        _expectStoryEmptyState();
        _expectSelectedDestination(tester, '故事');
      });

      testWidgets('角色搜索无虚构匹配，清空按钮恢复真实空态', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _selectDestination(tester, '角色');
        _expectCharactersEmptyState();

        await tester.enterText(_searchField(), '林间旅人');
        await _pumpUi(tester);
        expect(find.text('没有找到相关角色'), findsOneWidget);
        expect(find.text('还没有角色'), findsNothing);

        await _tap(tester, find.byTooltip('清空搜索'));
        expect(
          tester.widget<TextField>(_searchField()).controller!.text,
          isEmpty,
        );
        _expectCharactersEmptyState();
        expect(find.text('没有找到相关角色'), findsNothing);
      });

      testWidgets('故事及角色导入入口只展示真实预览，关闭后不会创建数据', (tester) async {
        await _pumpApp(tester, size: viewport.value);

        await _tap(tester, find.text('导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.byTooltip('关闭导入预览'));
        expect(find.text(_importPreviewMessage), findsNothing);
        _expectStoryEmptyState();

        await _selectDestination(tester, '角色');
        await _tap(tester, find.widgetWithText(FilledButton, '导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.text('知道了'));
        expect(find.text(_importPreviewMessage), findsNothing);
        _expectCharactersEmptyState();

        await _tap(tester, find.byTooltip('导入角色卡（预览）'));
        _expectImportPreview();
        await tester.binding.handlePopRoute();
        await _pumpUi(tester);
        expect(find.text(_importPreviewMessage), findsNothing);
        _expectSelectedDestination(tester, '角色');
        _expectCharactersEmptyState();

        await _selectDestination(tester, '故事');
        _expectStoryEmptyState();
      });

      testWidgets('2 倍系统字体下故事、角色、导入与我的仍可滚动操作', (tester) async {
        await _pumpApp(tester, size: viewport.value, textScale: 2);

        _expectStoryEmptyState();
        expect(
          MediaQuery.textScalerOf(tester.element(find.byType(StoryEmptyState)))
              .scale(16),
          32,
        );

        await _tap(tester, find.text('浏览角色'));
        _expectCharactersEmptyState();
        expect(_searchField(), findsOneWidget);
        await _tap(tester, find.widgetWithText(FilledButton, '导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.text('知道了'));
        _expectCharactersEmptyState();

        await _selectDestination(tester, '我的');
        await _tap(tester, find.text('浅色'));
        expect(_themeMode(tester), ThemeMode.light);
        _expectSelectedDestination(tester, '我的');

        await _selectDestination(tester, '故事');
        _expectStoryEmptyState();
        _expectSelectedDestination(tester, '故事');
      });
    });
  }

  testWidgets('我的主题控制即时生效，只有跟随系统模式响应系统明暗变化', (tester) async {
    await _pumpApp(tester, size: const Size(360, 800));
    expect(_themeMode(tester), ThemeMode.dark);
    expect(_brightness(tester), Brightness.dark);

    await _selectDestination(tester, '我的');
    expect(find.textContaining('暂不保存到本地'), findsOneWidget);
    await _tap(tester, find.text('浅色'));
    expect(_themeMode(tester), ThemeMode.light);
    expect(_brightness(tester), Brightness.light);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _pumpUi(tester);
    expect(_brightness(tester), Brightness.light);

    await _tap(tester, find.text('深色'));
    expect(_themeMode(tester), ThemeMode.dark);
    expect(_brightness(tester), Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await _pumpUi(tester);
    expect(_brightness(tester), Brightness.dark);

    await _tap(tester, find.text('跟随系统'));
    expect(_themeMode(tester), ThemeMode.system);
    expect(_brightness(tester), Brightness.light);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _pumpUi(tester);
    expect(_brightness(tester), Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await _pumpUi(tester);
    expect(_brightness(tester), Brightness.light);
    _expectSelectedDestination(tester, '我的');

    await _selectDestination(tester, '故事');
    _expectStoryEmptyState();
    expect(_themeMode(tester), ThemeMode.system);
  });

  testWidgets('系统要求减少动画时仍显示故事并可导航与关闭导入预览', (tester) async {
    await _pumpApp(tester, size: const Size(320, 640), disableAnimations: true);

    _expectStoryEmptyState();
    expect(
      MediaQuery.disableAnimationsOf(
        tester.element(find.byType(StoryEmptyState)),
      ),
      isTrue,
    );
    expect(tester.binding.transientCallbackCount, 0, reason: '减少动画模式不应保留循环动画帧');

    await _tap(tester, find.text('导入角色卡'));
    _expectImportPreview();
    await _tap(tester, find.byTooltip('关闭导入预览'));
    _expectStoryEmptyState();

    await _tap(tester, find.text('浏览角色'));
    _expectCharactersEmptyState();
    await _selectDestination(tester, '我的');
    _expectSelectedDestination(tester, '我的');
    await _selectDestination(tester, '故事');
    _expectStoryEmptyState();
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Size size,
  double textScale = 1,
  bool disableAnimations = false,
}) async {
  final semantics = tester.ensureSemantics();
  addTearDown(semantics.dispose);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: disableAnimations);

  await tester.pumpWidget(const YetanApp());
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  // Intro/ambient animations and a focused cursor can keep scheduling frames.
  // Never wait for the whole app to settle; finish only bounded transitions.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '渲染与交互不应产生异常或布局溢出');
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await _pumpUi(tester);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pumpUi(tester);
}

Future<void> _selectDestination(WidgetTester tester, String label) => _tap(
  tester,
  find.descendant(
    of: find.byType(NightNavigationBar),
    matching: find.text(label),
  ),
);

Finder _searchField() => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == '搜索角色',
  description: 'hint 为「搜索角色」的 TextField',
);

void _expectStoryEmptyState() {
  expect(find.byType(StoryEmptyState), findsOneWidget);
  expect(find.text('故事，尚待开篇'), findsOneWidget);
  expect(find.text('先去角色库看看，或带来自己的角色卡。'), findsOneWidget);
  expect(find.text('还没有角色'), findsNothing);
}

void _expectCharactersEmptyState() {
  expect(find.byType(LibraryPage), findsOneWidget);
  expect(find.text('还没有角色'), findsOneWidget);
  expect(find.text('没有找到相关角色'), findsNothing);
  expect(find.byType(StoryEmptyState), findsNothing);
}

void _expectImportPreview() {
  expect(find.text(_importPreviewMessage), findsOneWidget);
  expect(find.text('计划支持的格式'), findsOneWidget);
  expect(find.text('PNG 角色卡、JSON、CHARX'), findsOneWidget);
  expect(find.text(_importDisclaimer), findsOneWidget);
}

void _expectSelectedDestination(WidgetTester tester, String selectedLabel) {
  for (final label in const ['故事', '角色', '我的']) {
    final destination = find.descendant(
      of: find.byType(NightNavigationBar),
      matching: find.bySemanticsLabel(label),
    );
    expect(destination, findsOneWidget);
    expect(
      tester.getSemantics(destination),
      isSemantics(
        label: label,
        isButton: true,
        isSelected: label == selectedLabel,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
  }
}

ThemeMode? _themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;

Brightness _brightness(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(NightNavigationBar))).brightness;
