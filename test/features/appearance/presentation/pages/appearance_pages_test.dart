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
import 'package:nyx/features/appearance/presentation/widgets/appearance_quick_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/theme_token_exchange_sheet.dart';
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

  testWidgets('外观首页提供主题选择和自定义入口', (tester) async {
    final opened = <String>[];
    final selected = <NyxTheme>[];
    await pumpPage(
      tester,
      AppearanceHubPage(
        onSelectTheme: selected.add,
        onOpenCanvas: () => opened.add('canvas'),
        onOpenLocalAssets: () => opened.add('local-assets'),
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

    expect(find.text('导入与管理背景图片'), findsOneWidget);
    for (final title in [
      '画布与背景',
      '本地背景图库',
      '气泡与排版',
      '字体与高亮',
      '自定义气泡样式',
    ]) {
      final row = find.widgetWithText(ListTile, title);
      await tester.ensureVisible(row);
      await tester.tap(row);
    }
    expect(opened, ['canvas', 'local-assets', 'bubble', 'typography', 'custom']);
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
    expect(appearance.value.showAvatar, isTrue);
    final toggle = find.widgetWithText(SwitchListTile, '显示头像');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(appearance.value.showAvatar, isFalse);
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
    expect(find.widgetWithText(AppBar, '自定义气泡样式'), findsOneWidget);
    final editor = find.byType(TextField);
    String draft() => tester.widget<TextField>(editor).controller!.text;
    await tester.tap(find.text('填入示例'));
    await tester.pumpAndSettle();
    expect(draft(), contains('background-color: #26344A'));
    expect(find.text('实时预览'), findsOneWidget);
    expect(find.text('走吧，前面还有一盏灯。'), findsOneWidget);
    const script = "throw new Error('must not run');";
    await tester.enterText(editor, script);
    await tester.pumpAndSettle();
    expect(draft(), script);
    expect(find.text('走吧，前面还有一盏灯。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(draft(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp 窄屏与两倍字号下各外观页面与弹窗无溢出且深浅主题正常渲染', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);

    Future<void> pumpCompact(Widget child, {required NyxTheme tokens}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNyxTheme(tokens),
          themeAnimationDuration: Duration.zero,
          builder: (context, widget) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.0),
              padding: const EdgeInsets.only(bottom: 24),
            ),
            child: widget!,
          ),
          home: child,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    for (final tokens in [NyxTheme.paperInk, NyxTheme.darkStar]) {
      await pumpCompact(
        AppearanceHubPage(
          onSelectTheme: (_) {},
          onOpenCanvas: () {},
          onOpenLocalAssets: () {},
          onOpenBubbleLayout: () {},
          onOpenTypography: () {},
          onOpenCustomStyle: () {},
          onOpenTokenExchange: () {},
        ),
        tokens: tokens,
      );
      await pumpCompact(BubbleLayoutPage(appearance: appearance), tokens: tokens);
      await pumpCompact(
        CanvasSettingsPage(
          onBackgroundChanged: (_) {},
          onDimChanged: (_) {},
          onBlurChanged: (_) {},
          error: '外观设置未能保存，请重试',
          onRetry: () {},
        ),
        tokens: tokens,
      );
      await pumpCompact(
        TypographySettingsPage(
          onReadingSizeChanged: (_) {},
          onLineHeightChanged: (_) {},
          onReadingFontChanged: (_) {},
          onResetLineHeight: () {},
          error: '外观设置未能保存，请重试',
          onRetry: () {},
        ),
        tokens: tokens,
      );
      await pumpCompact(const CustomStylePage(), tokens: tokens);
      await pumpCompact(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: AppearanceQuickControls(
              onOpen: () {},
              onSelectTheme: (_) {},
              onLayoutChanged: (_) {},
              onReadingSizeChanged: (_) {},
            ),
          ),
        ),
        tokens: tokens,
      );
      await pumpCompact(
        Scaffold(
          body: ThemeTokenExchangeSheet(
            currentDefaults: appearance.settings.defaults,
            onApplyTokens: (_) {},
          ),
        ),
        tokens: tokens,
      );
    }
  });
}
