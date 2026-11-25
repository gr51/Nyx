// 验证外观设置页面的导航入口、主题选择与阅读效果预览交互。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/presentation/pages/appearance_hub_page.dart';
import 'package:nyx/features/appearance/presentation/pages/bubble_layout_page.dart';
import 'package:nyx/features/appearance/presentation/pages/canvas_settings_page.dart';
import 'package:nyx/features/appearance/presentation/pages/custom_style_page.dart';
import 'package:nyx/features/appearance/presentation/pages/typography_settings_page.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_preview.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_dialogue_box.dart';

void main() {
  final lightTheme = buildNyxTheme(NyxTheme.paperInk);

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    NyxAppearanceController? appearance,
  }) async {
    await tester.pumpWidget(
      appearance == null
          ? MaterialApp(theme: lightTheme, home: page)
          : ValueListenableBuilder<NyxAppearance>(
              valueListenable: appearance,
              child: page,
              builder: (context, current, child) => MaterialApp(
                theme: buildNyxTheme(current.tokensFor(Brightness.light)),
                themeAnimationDuration: Duration.zero,
                home: child,
              ),
            ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  AppearancePreview preview(WidgetTester tester) =>
      tester.widget(find.byType(AppearancePreview));

  testWidgets('外观首页只有主题选择和四个自定义入口', (tester) async {
    final opened = <String>[];
    final selected = <NyxTheme>[];
    await pumpPage(
      tester,
      AppearanceHubPage(
        onSelectTheme: selected.add,
        onOpenCanvas: () => opened.add('canvas'),
        onOpenBubbleLayout: () => opened.add('bubble'),
        onOpenTypography: () => opened.add('typography'),
        onOpenCustomStyle: () => opened.add('custom'),
      ),
    );

    expect(find.widgetWithText(AppBar, '外观'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
    expect(find.byType(AppearancePreview), findsNothing);
    expect(find.text('精选整机主题'), findsNothing);
    expect(find.text('4 PRESETS'), findsNothing);
    expect(find.text('4 SUBPAGES'), findsNothing);
    for (final preset in NyxTheme.allPresets) {
      expect(find.widgetWithText(OutlinedButton, preset.name), findsOneWidget);
    }
    await tester.tap(find.text('暗夜星穹'));
    expect(selected, [NyxTheme.darkStar]);

    for (final title in ['画布与背景', '气泡与排版', '字体与高亮', '自定义样式与脚本']) {
      final row = find.widgetWithText(ListTile, title);
      await tester.ensureVisible(row);
      await tester.tap(row);
    }
    expect(opened, ['canvas', 'bubble', 'typography', 'custom']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('画布设置写回全局并由当前主题渲染', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    await pumpPage(
      tester,
      CanvasSettingsPage(
        onBackgroundChanged: appearance.setBackground,
        onDimChanged: appearance.setBackgroundDim,
        onBlurChanged: appearance.setBackgroundBlur,
      ),
      appearance: appearance,
    );
    await tester.tap(find.text('靛青夜雾'));
    await tester.pumpAndSettle();
    expect(appearance.value.background, AppearanceBackground.mist);
    for (final slider in find.byType(Slider).evaluate()) {
      final control = find.byWidget(slider.widget);
      await tester.ensureVisible(control);
      await tester.tap(control);
    }
    await tester.pumpAndSettle();
    expect(appearance.value.backgroundDim, greaterThan(0));
    expect(appearance.value.backgroundBlur, greaterThan(0));
  });

  testWidgets('三种阅读排版更新预览，气泡开关真实写回', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    await pumpPage(
      tester,
      BubbleLayoutPage(appearance: appearance),
      appearance: appearance,
    );
    expect(find.text('18 像素'), findsOneWidget);
    expect(find.byType(GalgameDialogueBox), findsNothing);
    for (final (label, layout) in const [
      ('小说模式', NyxLayoutMode.novel),
      ('视觉小说模式', NyxLayoutMode.galgame),
      ('气泡模式', NyxLayoutMode.bubble),
    ]) {
      final option = find.text(label);
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(appearance.value.layout, layout);
      expect(
        find.byType(GalgameDialogueBox),
        layout == NyxLayoutMode.galgame ? findsOneWidget : findsNothing,
      );
    }
    expect(appearance.value.showAvatar, isFalse);
    final toggle = find.widgetWithText(SwitchListTile, '显示头像');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(appearance.value.showAvatar, isTrue);
    expect(find.text('网页卡片透明接管'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('正文字号写回全局，强调色预览仍可调整', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    await pumpPage(
      tester,
      TypographySettingsPage(
        onReadingSizeChanged: appearance.setReadingSize,
        onLineHeightChanged: appearance.setLineHeight,
        onReadingFontChanged: appearance.setReadingFont,
        onResetLineHeight: appearance.resetLineHeight,
      ),
      appearance: appearance,
    );
    expect(find.text('14.5 像素'), findsOneWidget);
    await tester.tapAt(
      tester.getCenter(find.byType(Slider).first) + const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    final sample = tester.widget<Text>(find.text('星芒在观测窗上微微闪烁。'));
    expect(appearance.value.readingSize, greaterThan(14.5));
    expect(sample.style?.fontSize, closeTo(appearance.value.readingSize, 1e-8));
    await tester.tap(find.text('引号对话高亮色 (“…”)'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '主题色'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
    expect(preview(tester).quoteColor, lightTheme.colorScheme.primary);
    expect(tester.takeException(), isNull);
  });

  testWidgets('style editor preview stays independent of CSS and JS draft', (
    tester,
  ) async {
    await pumpPage(tester, const CustomStylePage());
    expect(find.widgetWithText(AppBar, '自定义样式与脚本'), findsOneWidget);
    final editor = find.byType(TextField);
    String draft() => tester.widget<TextField>(editor).controller!.text;
    await tester.tap(find.text('填入示例'));
    await tester.pumpAndSettle();
    expect(draft(), contains('border: 1px dashed'));
    const script = "throw new Error('must not run');";
    await tester.enterText(editor, script);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('预览效果'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.byType(AppearancePreview)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text(script)),
      findsNothing,
    );
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    expect(draft(), script);
    await tester.tap(find.text('清空样式'));
    await tester.pumpAndSettle();
    expect(draft(), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
