// 验证设置页的主题模式切换与回调。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';

void main() {
  testWidgets('完整设置在窄屏大字号下保持标题宽度并避开系统安全区', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.darkStar),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(2),
            padding: const EdgeInsets.fromLTRB(12, 24, 12, 48),
          ),
          child: child!,
        ),
        home: SettingsPage(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
          onImmersiveModeChanged: (_) {},
          onCharacterExpressionsChanged: (_) {},
          onSendKeyChanged: (_) {},
          onSmoothPriorityChanged: (_) {},
          onConfirmBeforeSendChanged: (_) {},
          onConfirmBeforeRegenerateChanged: (_) {},
          onConfirmBeforeDeleteChanged: (_) {},
        ),
      ),
    );
    await _pumpUi(tester);
    final sendKey = find.byKey(const Key('settings-send-key'));
    await tester.scrollUntilVisible(sendKey, 160);
    await _pumpUi(tester);
    expect(tester.getSize(find.text('发送键')).width, greaterThanOrEqualTo(102));
    final list = find.byType(ListView);
    expect(tester.getRect(list).left, greaterThanOrEqualTo(12));
    expect(tester.getRect(list).right, lessThanOrEqualTo(308));
    expect(tester.getRect(list).bottom, lessThanOrEqualTo(592));
  });

  testWidgets('小屏大字号的发送键选项可滚动选择', (tester) async {
    final selections = <ChatSendKey>[];
    await _pumpContent(
      tester,
      SettingsPage(
        themeMode: ThemeMode.system,
        onThemeModeChanged: (_) {},
        onSendKeyChanged: selections.add,
      ),
      textScale: 2,
      width: 320,
    );
    tester.view.physicalSize = const Size(320, 480);
    await _pumpUi(tester);
    final sendKey = find.byKey(const Key('settings-send-key'));
    await tester.scrollUntilVisible(sendKey, 160);
    await _pumpUi(tester);
    await tester.tap(sendKey);
    await _pumpUi(tester);
    final option = find.byKey(const Key('settings-send-key-enter'));
    await tester.ensureVisible(option);
    await _pumpUi(tester);
    await tester.tap(option);
    await _pumpUi(tester);
    expect(selections, [ChatSendKey.enter]);
  });

  testWidgets('320dp 与两倍字体下所有设置入口和保存重试可触达', (tester) async {
    final calls = <String>[];
    VoidCallback callback(String name) =>
        () => calls.add(name);
    await _pumpContent(
      tester,
      SettingsPage(
        themeMode: ThemeMode.system,
        onThemeModeChanged: (_) {},
        saveFailed: true,
        onRetrySave: callback('重试'),
        onOpenBackup: callback('备份与恢复'),
        onOpenTrash: callback('回收站'),
        onOpenStorage: callback('存储管理'),
        onOpenUsageStats: callback('用量统计'),
        onOpenOnboarding: callback('查看新手引导'),
        onOpenKernelDiagnosis: callback('内核诊断'),
      ),
      textScale: 2,
      width: 320,
    );
    for (final label in [
      '重试',
      '备份与恢复',
      '回收站',
      '存储管理',
      '用量统计',
      '查看新手引导',
      '内核诊断',
    ]) {
      await tester.scrollUntilVisible(find.text(label), 160);
      await _pumpUi(tester);
      await tester.tap(find.text(label));
      await _pumpUi(tester);
      expect(calls.last, label);
    }
  });

  testWidgets('现有构造调用可使用已注册的回收站路由且不显示兼容包入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        routes: {'/settings/trash': (_) => const Scaffold(body: Text('回收站目标'))},
        home: SettingsPage(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
        ),
      ),
    );
    expect(find.text('兼容包管理'), findsNothing);
    expect(find.text('兼容矩阵与许可'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-trash')),
      160,
    );
    await tester.tap(find.byKey(const Key('settings-trash')));
    await tester.pumpAndSettle();
    expect(find.text('回收站目标'), findsOneWidget);
  });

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

Future<void> _pumpContent(
  WidgetTester tester,
  Widget content, {
  double textScale = 1,
  double width = 360,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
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
