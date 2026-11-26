// 验证思考折叠块的开合、增量保态、空内容及窄屏大字和减少动效下的滚动行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_reasoning_panel.dart';
import 'package:nyx/features/stories/presentation/widgets/message_context_sheet.dart';

Future<void> _mount(
  WidgetTester tester,
  Widget child, {
  bool narrow = false,
  bool reducedMotion = false,
  bool accessibleNavigation = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = narrow
      ? const Size(320, 640)
      : const Size(400, 900);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(narrow ? 2 : 1),
          disableAnimations: reducedMotion,
          accessibleNavigation: accessibleNavigation,
        ),
        child: child!,
      ),
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认收起，点击展开只读文字并可再次收起', (tester) async {
    await _mount(tester, const ChatReasoningPanel(text: '合成推理内容'));
    expect(find.text('思考过程'), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);

    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, '合成推理内容');
    expect(text.enableInteractiveSelection, isTrue);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同一个流式折叠块更新文字时保持展开', (tester) async {
    final text = ValueNotifier('推理第一段');
    addTearDown(text.dispose);
    await _mount(
      tester,
      ValueListenableBuilder<String>(
        valueListenable: text,
        builder: (context, value, _) => ChatReasoningPanel(
          key: const ValueKey('live-reasoning'),
          text: value,
        ),
      ),
    );
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    text.value = '推理第一段，随后补充第二段';
    await tester.pumpAndSettle();
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      text.value,
    );
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('空字符串折叠块尺寸为零', (tester) async {
    await _mount(tester, const ChatReasoningPanel(text: ''));
    expect(find.text('思考过程'), findsNothing);
    expect(tester.getSize(find.byType(ChatReasoningPanel)), Size.zero);
  });

  for (final reduced in [false, true]) {
    testWidgets('320px 大字长推理可在176高度内滚动，减少动效=$reduced', (tester) async {
      final longText = List.generate(80, (i) => '合成推理第$i步：继续核对线索。').join('\n');
      await _mount(
        tester,
        ChatReasoningPanel(text: longText),
        narrow: true,
        reducedMotion: reduced,
      );
      await tester.tap(find.text('思考过程'));
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byType(ChatReasoningPanel),
        matching: find.byType(SingleChildScrollView),
      );
      expect(tester.getSize(scroll).height, lessThanOrEqualTo(176));
      final scrollable = find.descendant(of: scroll, matching: find.byType(Scrollable));
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      await tester.drag(scroll, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      final size = tester.widget<AnimatedSize>(find.byType(AnimatedSize));
      final rotation = tester.widget<AnimatedRotation>(find.byType(AnimatedRotation));
      expect(size.duration, reduced ? Duration.zero : isNot(Duration.zero));
      expect(rotation.duration, reduced ? Duration.zero : isNot(Duration.zero));
      await tester.tap(find.text('思考过程'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('辅助导航也将开合动画降为零时长', (tester) async {
    await _mount(
      tester,
      const ChatReasoningPanel(text: '辅助导航推理'),
      accessibleNavigation: true,
    );
    await tester.tap(find.text('思考过程'));
    await tester.pump();
    expect(tester.widget<AnimatedSize>(find.byType(AnimatedSize)).duration, Duration.zero);
    expect(find.byType(SelectableText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final reasoning in <String?>[null, '']) {
    testWidgets('消息的空推理 $reasoning 不占用正文之前的空间', (tester) async {
      final value = ValueNotifier<String?>(reasoning);
      addTearDown(value.dispose);
      await _mount(
        tester,
        ValueListenableBuilder<String?>(
          valueListenable: value,
          builder: (context, text, _) => ChatDialogueMessage(
            body: '合成正文',
            isUser: false,
            isStreaming: true,
            reasoning: text,
          ),
        ),
      );
      expect(find.byType(ChatReasoningPanel), findsNothing);
      final bodyPosition = tester.getTopLeft(find.text('合成正文'));
      value.value = reasoning == null ? '' : null;
      await tester.pumpAndSettle();
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(tester.getTopLeft(find.text('合成正文')), bodyPosition);
    });
  }

  testWidgets('正文投影和消息操作预览不包含推理，复制仍使用正文回调', (tester) async {
    var copied = '';
    const body = '仅供复制的合成正文';
    final message = ChatDialogueMessage(
      body: body,
      isUser: false,
      isStreaming: true,
      reasoning: '不应复制的合成推理',
      onCopy: () => copied = body,
    );
    await _mount(tester, message);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(message.body, body);
    expect(message.textAt(0), body);
    await tester.longPress(find.text(body));
    await tester.pumpAndSettle();
    final sheet = find.byType(MessageContextSheet);
    expect(tester.widget<MessageContextSheet>(sheet).preview, body);
    expect(find.descendant(of: sheet, matching: find.text('不应复制的合成推理')), findsNothing);
    await tester.tap(find.descendant(of: sheet, matching: find.text('复制')));
    expect(copied, body);
  });
}
