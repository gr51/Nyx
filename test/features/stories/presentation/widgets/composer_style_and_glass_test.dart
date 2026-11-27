// 验证三种输入区布局、公共操作和玻璃降级开关对背景滤镜及草稿的影响。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_composer.dart';

void main() {
  for (final style in ComposerStyle.values) {
    testWidgets('${style.name} 渲染对应布局并保留输入、发送和快捷操作', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final sent = <String>[];
      var actions = 0;
      var expanded = 0;
      await tester.pumpWidget(
        _app(
          style: style,
          controller: controller,
          onSend: sent.add,
          onOpenActions: () => actions++,
          onExpand: () => expanded++,
        ),
      );

      expect(find.byType(TextField), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-editor')), findsOneWidget);
      expect(find.byTooltip('快捷动作'), findsOneWidget);
      expect(find.byTooltip('展开草稿编辑器'), findsOneWidget);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(
        tester
            .widgetList<PluginSlotHost>(find.byType(PluginSlotHost))
            .map((widget) => widget.slot),
        unorderedEquals([
          PluginSlotId.composerSuggestions,
          PluginSlotId.composerToolbar,
          PluginSlotId.composerLeading,
          PluginSlotId.composerTrailing,
        ]),
      );
      final editorSurface = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final decoration = editorSurface.decoration! as BoxDecoration;
      expect(
        decoration.borderRadius,
        BorderRadius.circular(style == ComposerStyle.floating ? 26 : 12),
      );
      expect(
        decoration.boxShadow,
        style == ComposerStyle.floating ? isNotEmpty : isNull,
      );
      final actionRect = tester.getRect(find.byTooltip('快捷动作'));
      final editorRect = tester.getRect(find.byType(TextField));
      if (style == ComposerStyle.toolbar) {
        expect(actionRect.bottom, lessThanOrEqualTo(editorRect.top));
        expect(
          tester.getRect(find.byTooltip('展开草稿编辑器')).bottom,
          lessThanOrEqualTo(editorRect.top),
        );
      } else {
        expect(actionRect.right, lessThanOrEqualTo(editorRect.left));
        expect(
          actionRect.center.dy,
          inInclusiveRange(editorRect.top, editorRect.bottom),
        );
      }

      await tester.tap(find.byTooltip('快捷动作'));
      await tester.tap(find.byTooltip('展开草稿编辑器'));
      await tester.enterText(find.byType(TextField), '  测试消息  ');
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      expect(actions, 1);
      expect(expanded, 1);
      expect(sent, ['测试消息']);
      expect(controller.text, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final imageBackground in [false, true]) {
      testWidgets(
        '${style.name} ${imageBackground ? '图片' : '纹理'}背景开启降级后移除滤镜且保留编辑器',
        (tester) async {
          final controller = TextEditingController(text: '未发送的草稿');
          addTearDown(controller.dispose);
          Widget build(bool degrade) => _app(
            style: style,
            controller: controller,
            background: imageBackground
                ? AppearanceBackground.plain
                : AppearanceBackground.mist,
            selection: imageBackground
                ? BackgroundImageSelection.image(
                    BackgroundImageRef('background-${'a' * 64}.png'),
                  )
                : null,
            degrade: degrade,
          );
          await tester.pumpWidget(build(false));
          expect(find.byType(BackdropFilter), findsOneWidget);
          final editor = tester.state<EditableTextState>(
            find.byType(EditableText),
          );
          await tester.pumpWidget(build(true));
          await tester.pumpAndSettle();
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.state(find.byType(EditableText)), same(editor));
          expect(controller.text, '未发送的草稿');
          await tester.pumpWidget(build(false));
          await tester.pumpAndSettle();
          expect(find.byType(BackdropFilter), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('纯色背景即使关闭降级也无需滤镜', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        style: ComposerStyle.floating,
        controller: controller,
        degrade: false,
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Widget _app({
  required ComposerStyle style,
  required TextEditingController controller,
  bool degrade = true,
  AppearanceBackground background = AppearanceBackground.plain,
  BackgroundImageSelection? selection,
  ValueChanged<String>? onSend,
  VoidCallback? onOpenActions,
  VoidCallback? onExpand,
}) => MaterialApp(
  theme: buildNyxTheme(
    NyxTheme.paperInk.copyWith(
      composerStyle: style,
      glassDegradeOnLowPerf: degrade,
      background: background,
    ),
  ),
  home: Scaffold(
    body: BackgroundImageSelectionScope(
      selection: selection,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ChatComposer(
          controller: controller,
          onOpenActions: onOpenActions ?? () {},
          onSend: onSend ?? (_) {},
          onExpand: onExpand,
        ),
      ),
    ),
  ),
);
