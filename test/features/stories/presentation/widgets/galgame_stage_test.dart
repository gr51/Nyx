// 验证视觉小说舞台的台词、回复切换、输入和无障碍排版行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_dialogue_box.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_scene.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_galgame_stage.dart';

const _speaker = '测试角色';
const _userLine = '测试台词';
const _original = '原始回复';
const _alternate = '另一版回复';
const _messages = [
  ChatDialogueMessage(body: _userLine, isUser: true),
  ChatDialogueMessage(
    key: ValueKey('reply'),
    body: _original,
    isUser: false,
    speaker: _speaker,
    alternatives: [_alternate],
  ),
];

void main() {
  testWidgets('视觉小说切同一条回复，履历和另外两种排版使用同一版本', (tester) async {
    final layout = await _pumpConversation(tester);
    expect(find.byType(NyxGalgameStage), findsOneWidget);
    expect(find.text(_speaker), findsOneWidget);
    expect(find.text(_original), findsOneWidget);
    expect(find.text(_userLine), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(_replyArrow(tester, '上一个备选回复').onPressed, isNull);

    await _tap(tester, find.byTooltip('下一个备选回复'));
    expect(find.text(_alternate), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(_replyArrow(tester, '下一个备选回复').onPressed, isNull);
    await tester.drag(find.text(_alternate), const Offset(115, 0));
    await tester.pumpAndSettle();
    expect(find.text(_original), findsOneWidget);
    await tester.drag(find.text(_original), const Offset(-115, 0));
    await tester.pumpAndSettle();
    expect(find.text(_alternate), findsOneWidget);

    await _tap(tester, find.widgetWithText(TextButton, '对话履历'));
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text(_userLine)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text(_alternate)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text(_original)),
      findsNothing,
    );
    await _tap(tester, find.byTooltip('关闭履历'));

    layout.value = NyxLayoutMode.novel;
    await tester.pumpAndSettle();
    expect(find.byType(GalgameDialogueBox), findsNothing);
    expect(find.text('你'), findsOneWidget);
    expect(find.text(_userLine), findsOneWidget);
    expect(find.text(_alternate), findsOneWidget);
    expect(tester.widget<Text>(find.text(_alternate)).style?.height, 1.75);
    layout.value = NyxLayoutMode.bubble;
    await tester.pumpAndSettle();
    expect(find.text('你'), findsNothing);
    expect(
      tester.getCenter(find.text(_userLine)).dx,
      greaterThan(tester.getCenter(find.text(_alternate)).dx),
    );
    expect(tester.widget<Text>(find.text(_alternate)).style?.height, 1.55);
    expect(tester.takeException(), isNull);
  });

  testWidgets('赏图显隐与折叠回复保留草稿，未接发送时禁用', (tester) async {
    final layout = await _pumpConversation(tester, withArt: true);
    final scene = find.byType(GalgameScene);
    expect(
      find.descendant(of: scene, matching: find.byType(Image)),
      findsNWidgets(2),
    );
    await tester.tapAt(const Offset(160, 145));
    await tester.pumpAndSettle();
    expect(find.byType(GalgameDialogueBox), findsNothing);
    expect(find.text('测试页头'), findsNothing);
    expect(scene, findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('恢复对话界面'));
    expect(find.text('测试页头'), findsOneWidget);
    expect(find.byType(GalgameDialogueBox), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '继续剧情'))
          .onPressed,
      isNull,
    );

    await _tap(tester, find.widgetWithText(TextButton, '回复'));
    final field = find.byType(TextField);
    await tester.enterText(field, '草稿不会消失');
    expect(_replyArrow(tester, '发送（暂不可用）').onPressed, isNull);
    await _tap(tester, find.widgetWithText(TextButton, '收起'));
    expect(field, findsNothing);
    await _tap(tester, find.widgetWithText(TextButton, '回复'));
    expect(tester.widget<TextField>(field).controller?.text, '草稿不会消失');
    layout.value = NyxLayoutMode.bubble;
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller?.text, '草稿不会消失');
  });

  testWidgets('小屏大字和键盘下可读长台词，发送只转发给提供的回调', (tester) async {
    final sent = <String>[];
    final longText = List.filled(35, '这是用于检查滚动的台词。').join('\n');
    await _pumpConversation(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      disableAnimations: true,
      messages: [
        ChatDialogueMessage(isUser: false, body: longText, speaker: _speaker),
      ],
      onSend: sent.add,
    );
    expect(find.byTooltip('下一个备选回复'), findsNothing);
    expect(find.text(longText), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, '回复'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(field.hitTestable(), findsOneWidget);
    for (final text in ['非空草稿', '  测试回复  ']) {
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(field),
        isSemantics(label: '消息', value: text, isTextField: true),
      );
    }
    await _tap(tester, find.byTooltip('发送'));
    expect(sent, ['测试回复']);
    expect(field, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('视觉小说无自定义背景时使用默认舞台底图', (tester) async {
    await _pumpConversation(tester);
    final background = find.descendant(
      of: find.byType(GalgameSceneBackground),
      matching: find.byType(Image),
    );
    expect(background, findsOneWidget);
    expect(
      tester.widget<Image>(background).image,
      const AssetImage(GalgameSceneBackground.defaultAsset),
    );
  });

  testWidgets('视觉小说没有可用消息时仍渲染真实空态', (tester) async {
    await _pumpConversation(tester, messages: const []);
    expect(find.byType(NyxGalgameStage), findsNothing);
    expect(find.text('测试空态'), findsOneWidget);
    expect(find.byTooltip('发送（暂不可用）'), findsOneWidget);
  });

  testWidgets('视觉小说对话处显示角色头像并响应显示头像开关', (tester) async {
    const portrait = AssetImage('assets/brand/nyx_static_icon.png');
    final showAvatar = ValueNotifier(true);
    addTearDown(showAvatar.dispose);
    await _pumpConversation(
      tester,
      showAvatar: showAvatar,
      messages: const [
        ChatDialogueMessage(
          body: _original,
          isUser: false,
          speaker: _speaker,
          portrait: portrait,
        ),
      ],
    );

    final dialogueBox = find.byType(GalgameDialogueBox);
    final avatarFinder = find.descendant(
      of: dialogueBox,
      matching: find.byType(CharacterPortrait),
    );
    expect(avatarFinder, findsOneWidget);
    expect(tester.widget<CharacterPortrait>(avatarFinder).image, portrait);

    showAvatar.value = false;
    await tester.pumpAndSettle();
    expect(avatarFinder, findsNothing);
  });
}

IconButton _replyArrow(WidgetTester tester, String label) =>
    tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(label),
        matching: find.byType(IconButton),
      ),
    );

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<ValueNotifier<NyxLayoutMode>> _pumpConversation(
  WidgetTester tester, {
  Size size = const Size(360, 800),
  double textScale = 1,
  bool disableAnimations = false,
  bool withArt = false,
  ValueNotifier<bool>? showAvatar,
  List<Widget> messages = _messages,
  ValueChanged<String>? onSend,
}) async {
  final layout = ValueNotifier(NyxLayoutMode.galgame);
  final listenable = showAvatar == null
      ? layout
      : Listenable.merge([layout, showAvatar]);
  addTearDown(() {
    layout.dispose();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: disableAnimations);
  const artwork = AssetImage('assets/brand/nyx_static_icon.png');
  await tester.pumpWidget(
    AnimatedBuilder(
      animation: listenable,
      child: Scaffold(
        body: ChatConversation(
          header: const Text('测试页头'),
          messages: messages,
          emptyState: const Center(child: Text('测试空态')),
          onOpenActions: () {},
          stageBackground: withArt ? artwork : null,
          stageSprite: withArt ? artwork : null,
          onSend: onSend,
        ),
      ),
      builder: (context, child) => MaterialApp(
        theme: buildNyxTheme(
          NyxTheme.paperInk.copyWith(
            layoutMode: layout.value,
            showAvatar: showAvatar?.value ?? true,
          ),
        ),
        themeAnimationDuration: Duration.zero,
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return layout;
}
