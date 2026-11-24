// 验证设置页的主题模式切换与回调。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';

void main() {
  testWidgets('设置页将系统、浅色与深色选择交给主题回调', (tester) async {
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
    expect(find.text('外观未能保存'), findsNothing);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('保存失败时才显示原因和重试入口', (tester) async {
    var retries = 0;
    await _pumpContent(
      tester,
      SettingsPage(
        themeMode: ThemeMode.light,
        onThemeModeChanged: (_) {},
        saveFailed: true,
        onRetrySave: () => retries++,
      ),
    );
    await _pumpUi(tester);
    expect(find.text('外观未能保存'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await _pumpUi(tester);
    expect(retries, 1);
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
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
