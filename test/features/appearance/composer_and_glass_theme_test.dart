// 验证输入区外观、玻璃降级、长消息阅读与会话外观作用域。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/services/theme_token_exchange.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_layout_controls.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/pages/chat_appearance_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_composer.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

void main() {
  testWidgets('输入区可选择三种样式并回传低性能降级开关', (tester) async {
    var selected = ComposerStyle.floating;
    var degraded = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: ComposerAppearanceControls(
            composerStyle: selected,
            glassDegradeOnLowPerf: degraded,
            onComposerStyleChanged: (value) => selected = value,
            onGlassDegradeChanged: (value) => degraded = value,
          ),
        ),
      ),
    );
    for (final style in ComposerStyle.values) {
      await tester.tap(find.text(switch (style) {
        ComposerStyle.floating => '悬浮胶囊',
        ComposerStyle.standard => '常规贴底',
        ComposerStyle.toolbar => '独立工具带',
      }));
      await tester.pumpAndSettle();
      expect(selected, style);
    }
    await tester.tap(find.byType(Switch));
    expect(degraded, isTrue);
  });

  testWidgets('玻璃降级时不创建 BackdropFilter', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    NyxTheme themed(bool degrade) => NyxTheme.paperInk.copyWith(
      background: AppearanceBackground.mist,
      glassDegradeOnLowPerf: degrade,
    );
    Widget app(bool degrade) => MaterialApp(
      theme: buildNyxTheme(themed(degrade)),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ChatComposer(onOpenActions: () {}, controller: controller),
        ),
      ),
    );

    await tester.pumpWidget(app(true));
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('长消息与嵌套 details 均按需展开', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ChatMarkdownBody('正文正文正文', collapseThreshold: 4),
                ChatMarkdownBody(
                  '<details><summary>外层</summary>外文\n'
                  '<details><summary>内层</summary>内文</details></details>',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('长消息'), findsOneWidget);
    expect(find.text('外层'), findsOneWidget);
    await tester.tap(find.text('长消息'));
    await tester.pumpAndSettle();
    expect(find.text('正文正文正文'), findsOneWidget);
    await tester.tap(find.text('外层'));
    await tester.pumpAndSettle();
    expect(find.text('内层'), findsOneWidget);
    await tester.tap(find.text('内层'));
    await tester.pumpAndSettle();
    expect(find.text('内文'), findsOneWidget);
  });

  testWidgets('会话外观写入覆盖对象，不改工坊默认值', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    final defaults = appearance.value;
    final session = <ChatAppearanceOverrides?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatAppearancePage(
          overrides: null,
          defaults: defaults,
          onChanged: session.add,
        ),
      ),
    );
    await tester.ensureVisible(find.text('独立工具带'));
    await tester.tap(find.text('独立工具带'));
    await tester.pumpAndSettle();
    expect(session.last?.composerStyle, ComposerStyle.toolbar);
    expect(session.last?.glassDegradeOnLowPerf, isNull);
    expect(appearance.composerStyle, ComposerStyle.floating);
    expect(appearance.value, defaults);
    await tester.pumpWidget(MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: Scaffold(body: BubbleLayoutControls(appearance: appearance)),
    ));
    await tester.ensureVisible(find.text('常规贴底'));
    await tester.tap(find.text('常规贴底'));
    await tester.pumpAndSettle();
    expect(appearance.composerStyle, ComposerStyle.standard);
    expect(session.single?.composerStyle, ComposerStyle.toolbar);
  });

  test('主题令牌 JSON 与字节格式往返保留全部新增字段', () {
    for (final style in ComposerStyle.values) {
      final tokens = NyxThemeTokens(
        mode: AppearanceMode.dark,
        lightPreset: LightPresetId.parchment,
        darkPreset: DarkPresetId.indigoMist,
        layout: AppearanceLayout.novel,
        readingSize: 16,
        lineHeight: 1.8,
        readingFont: ReadingFont.serif,
        background: AppearanceBackground.mist,
        backgroundDim: 20,
        backgroundBlur: 8,
        bubbleRadius: 15,
        bubbleBlur: 6,
        bubbleMaxWidth: 340,
        messageSpacing: 14,
        bubbleAlignment: BubbleAlignment.start,
        showAvatar: true,
        showName: false,
        composerStyle: style,
        glassDegradeOnLowPerf: true,
      );
      expect(ThemeTokenExchange.decode(ThemeTokenExchange.encode(tokens)), tokens);
      expect(ThemeTokenExchange.decodeBytes(ThemeTokenExchange.encodeBytes(tokens)), tokens);
    }
  });
}
