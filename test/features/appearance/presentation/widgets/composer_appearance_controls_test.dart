// 验证输入区外观控件写回全局设置，以及会话覆盖和逐项恢复。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_layout_controls.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/pages/chat_appearance_page.dart';

final _styles = find.byType(SegmentedButton<ComposerStyle>);
final _degrade = find.widgetWithText(SwitchListTile, '关闭输入区模糊');
final _resetStyle = find.widgetWithText(TextButton, '恢复全局输入区样式');
final _resetDegrade = find.widgetWithText(TextButton, '恢复全局材质降级设置');

void main() {
  testWidgets('三种输入区样式和材质开关通过工坊控件写回全局控制器', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    final changes = <ComposerAppearance>[];
    appearance.addListener(() => changes.add(appearance.settings.composer));

    await _pumpPage(
      tester,
      appearance,
      Scaffold(body: BubbleLayoutControls(appearance: appearance)),
    );
    _expectControls(tester, ComposerStyle.floating, true);

    for (final (label, style) in const [
      ('常规贴底', ComposerStyle.standard),
      ('独立工具带', ComposerStyle.toolbar),
      ('悬浮胶囊', ComposerStyle.floating),
    ]) {
      await _tap(tester, find.text(label));
      expect(appearance.composerStyle, style);
      _expectControls(tester, style, true);
    }
    for (final enabled in [false, true]) {
      await _tap(tester, _degrade);
      expect(appearance.glassDegradeOnLowPerf, enabled);
      _expectControls(tester, ComposerStyle.floating, enabled);
    }
    expect(changes, const [
      (composerStyle: ComposerStyle.standard, glassDegradeOnLowPerf: true),
      (composerStyle: ComposerStyle.toolbar, glassDegradeOnLowPerf: true),
      (composerStyle: ComposerStyle.floating, glassDegradeOnLowPerf: true),
      (composerStyle: ComposerStyle.floating, glassDegradeOnLowPerf: false),
      (composerStyle: ComposerStyle.floating, glassDegradeOnLowPerf: true),
    ]);
  });

  testWidgets('会话回调只修改覆盖，两个恢复按钮分别清除各自字段', (tester) async {
    final appearance = NyxAppearanceController()
      ..setComposerStyle(ComposerStyle.standard)
      ..setGlassDegradeOnLowPerf(true);
    addTearDown(appearance.dispose);
    final globalSettings = appearance.settings;
    final original = ChatAppearanceOverrides(showName: false);
    ChatAppearanceOverrides? overrides = original;
    final changes = <ChatAppearanceOverrides?>[];
    await _pumpPage(
      tester,
      appearance,
      StatefulBuilder(
        builder: (context, setState) => ChatAppearancePage(
          defaults: appearance.value,
          overrides: overrides,
          onChanged: (value) {
            changes.add(value);
            setState(() => overrides = value);
          },
        ),
      ),
    );
    _expectControls(tester, ComposerStyle.standard, true);
    expect(_resetStyle, findsNothing);
    expect(_resetDegrade, findsNothing);

    final styled = original.copyWith(composerStyle: ComposerStyle.toolbar);
    await _tap(tester, find.text('独立工具带'));
    expect(changes, [styled]);
    _expectControls(tester, ComposerStyle.toolbar, true);
    expect(_resetStyle, findsOneWidget);
    expect(_resetDegrade, findsNothing);

    final styledAndDegraded = styled.copyWith(glassDegradeOnLowPerf: false);
    await _tap(tester, _degrade);
    expect(changes, [styled, styledAndDegraded]);
    _expectControls(tester, ComposerStyle.toolbar, false);
    expect(_resetDegrade, findsOneWidget);
    expect(appearance.settings, globalSettings);

    final degradeOnly = original.copyWith(glassDegradeOnLowPerf: false);
    await _tap(tester, _resetStyle);
    expect(changes, [styled, styledAndDegraded, degradeOnly]);
    _expectControls(tester, ComposerStyle.standard, false);
    expect(_resetStyle, findsNothing);
    expect(_resetDegrade, findsOneWidget);

    await _tap(tester, _resetDegrade);
    expect(changes, [styled, styledAndDegraded, degradeOnly, original]);
    _expectControls(tester, ComposerStyle.standard, true);
    expect(_resetStyle, findsNothing);
    expect(_resetDegrade, findsNothing);
    expect(appearance.settings, globalSettings);
  });
}

Future<void> _pumpPage(
  WidgetTester tester,
  NyxAppearanceController appearance,
  Widget page,
) async {
  await tester.pumpWidget(
    ListenableBuilder(
      listenable: appearance,
      child: page,
      builder: (context, child) => MaterialApp(
        theme: buildNyxTheme(appearance.tokensFor(Brightness.light)),
        themeAnimationDuration: Duration.zero,
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void _expectControls(
  WidgetTester tester,
  ComposerStyle style,
  bool glassDegradeOnLowPerf,
) {
  expect(tester.widget<SegmentedButton<ComposerStyle>>(_styles).selected, {
    style,
  });
  expect(tester.widget<SwitchListTile>(_degrade).value, glassDegradeOnLowPerf);
}
