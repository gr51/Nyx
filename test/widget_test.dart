import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yetan/features/library/presentation/pages/library_page.dart';
import 'package:yetan/features/settings/presentation/pages/settings_page.dart';
import 'package:yetan/features/stories/presentation/widgets/story_empty_state.dart';

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('故事空态通过显式回调请求浏览角色与导入', (tester) async {
    var browseRequests = 0;
    var importRequests = 0;
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);

    await _pumpContent(
      tester,
      StoryEmptyState(
        onBrowseCharacters: () => browseRequests++,
        onImportCharacter: () => importRequests++,
      ),
    );

    final browseAction = find.widgetWithText(FilledButton, '浏览角色');
    await tester.ensureVisible(browseAction);
    await _pumpUi(tester);
    expect(
      tester.getSemantics(browseAction),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    await tester.tap(browseAction);
    await _pumpUi(tester);
    expect(browseRequests, 1);
    expect(importRequests, 0);

    final importAction = find.widgetWithText(TextButton, '导入角色卡');
    await tester.ensureVisible(importAction);
    await _pumpUi(tester);
    await tester.tap(importAction);
    await _pumpUi(tester);
    expect(browseRequests, 1);
    expect(importRequests, 1);
  });

  testWidgets('角色屏通过显式回调请求导入与打开我的设置', (tester) async {
    var importRequests = 0;
    var settingsRequests = 0;

    await _pumpContent(
      tester,
      LibraryPage(
        onImport: () => importRequests++,
        onOpenSettings: () => settingsRequests++,
      ),
    );

    expect(find.text('还没有角色'), findsOneWidget);
    final importAction = find.widgetWithText(FilledButton, '导入角色卡');
    await tester.ensureVisible(importAction);
    await _pumpUi(tester);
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
  });

  testWidgets('我的屏将系统、浅色与深色选择交给主题回调', (tester) async {
    var selectedMode = ThemeMode.dark;
    final changes = <ThemeMode>[];

    await _pumpContent(
      tester,
      StatefulBuilder(
        builder: (context, setState) => SettingsPage(
          themeMode: selectedMode,
          onThemeModeChanged: (mode) {
            changes.add(mode);
            setState(() => selectedMode = mode);
          },
        ),
      ),
    );

    await tester.tap(find.text('深色'));
    await _pumpUi(tester);
    expect(changes, isEmpty, reason: '已选模式不应重复触发修改');

    for (final option in const [
      (ThemeMode.system, '跟随系统'),
      (ThemeMode.light, '浅色'),
      (ThemeMode.dark, '深色'),
    ]) {
      final action = find.text(option.$2);
      await tester.ensureVisible(action);
      await _pumpUi(tester);
      await tester.tap(action);
      await _pumpUi(tester);
      expect(selectedMode, option.$1);
    }

    expect(changes, [ThemeMode.system, ThemeMode.light, ThemeMode.dark]);
    expect(find.textContaining('暂不保存到本地'), findsOneWidget);
  });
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
  // A cursor or ambient animation may repeat; advance a bounded number of frames.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
