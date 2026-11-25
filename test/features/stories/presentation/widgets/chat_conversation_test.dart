// 验证阅读保位、返回最新和主动发送定位，并检查非空草稿的输入语义。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_transcript.dart';

Finder get _transcriptScroll => find.descendant(
  of: find.byType(ChatTranscript),
  matching: find.byType(Scrollable),
);

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(_transcriptScroll).position;

List<Widget> _messages({int lines = 30}) => [
  for (var i = 0; i < 12; i++)
    SizedBox(height: 40.0 + i * 15, child: Text('历史消息 $i')),
  Text(List.filled(lines, '逐步更新的回复').join('\n')),
];

Future<void> _pumpConversation(
  WidgetTester tester, {
  required ValueNotifier<List<Widget>> messages,
  required TextEditingController draft,
  bool Function(String)? onSubmit,
  bool narrow = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = narrow
      ? const Size(320, 640)
      : const Size(360, 800);
  tester.platformDispatcher.textScaleFactorTestValue = narrow ? 2 : 1;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    messages.dispose();
    draft.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: Scaffold(
        body: ValueListenableBuilder<List<Widget>>(
          valueListenable: messages,
          builder: (context, value, _) => ChatConversation(
            header: const SizedBox(height: 52, child: Text('阅读测试')),
            messages: value,
            emptyState: const Text('空对话'),
            draftController: draft,
            onOpenActions: () {},
            onSubmit: onSubmit,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('缓慢上翻尚未跨过48像素时尺寸通知不跳底或中断拖拽', (tester) async {
    final messages = ValueNotifier(_messages());
    await _pumpConversation(
      tester,
      messages: messages,
      draft: TextEditingController(),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(_transcriptScroll),
    );
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    final position = _position(tester);
    final before = position.pixels;
    expect(position.extentAfter, inExclusiveRange(0, 48));

    final context = tester.element(_transcriptScroll);
    ScrollMetricsNotification(
      metrics: position.copyWith(),
      context: context,
    ).dispatch(context);
    await tester.pump();
    await tester.pump();
    expect(position.pixels, before);

    await gesture.moveBy(const Offset(0, 240));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(position.extentAfter, greaterThan(48));
    expect(find.text('回到最新').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('拖拽期间普通重建不跳底，结束后仍能返回最新并跟随增量', (tester) async {
    final messages = ValueNotifier(_messages());
    await _pumpConversation(
      tester,
      messages: messages,
      draft: TextEditingController(),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(_transcriptScroll),
    );
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    final before = _position(tester).pixels;
    messages.value = [...messages.value];
    await tester.pump();
    await tester.pump();
    expect(_position(tester).pixels, before);

    await gesture.moveBy(const Offset(0, 260));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('回到最新').hitTestable(), findsOneWidget);
    await tester.tap(find.text('回到最新'));
    await tester.pumpAndSettle();
    messages.value = _messages(lines: 35);
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('增量和草稿更新不拉回上翻位置，回到最新恢复跟随', (tester) async {
    final messages = ValueNotifier(_messages());
    final draft = TextEditingController();
    await _pumpConversation(tester, messages: messages, draft: draft);
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);

    await tester.drag(_transcriptScroll, const Offset(0, 350));
    await tester.pumpAndSettle();
    final before = _position(tester).pixels;
    expect(_position(tester).extentAfter, greaterThan(48));
    expect(find.text('回到最新').hitTestable(), findsOneWidget);

    messages.value = _messages(lines: 34);
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, before);
    await tester.enterText(find.byType(TextField), '正在编辑的草稿');
    messages.value = [...messages.value];
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, before);
    expect(find.text('回到最新').hitTestable(), findsOneWidget);

    await tester.tap(find.text('回到最新'));
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    messages.value = _messages(lines: 38);
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('手指离开后惯性抵达末尾也隐藏入口并恢复跟随', (tester) async {
    final messages = ValueNotifier(_messages());
    await _pumpConversation(
      tester,
      messages: messages,
      draft: TextEditingController(),
    );
    await tester.drag(_transcriptScroll, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('回到最新'), findsOneWidget);

    await tester.fling(_transcriptScroll, const Offset(0, -120), 1800);
    expect(_position(tester).extentAfter, greaterThan(48));
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    messages.value = _messages(lines: 35);
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅被接受的主动发送返回最新，拒绝发送保留阅读位置和草稿', (tester) async {
    final messages = ValueNotifier(_messages());
    final draft = TextEditingController();
    var accept = false;
    final submissions = <String>[];
    await _pumpConversation(
      tester,
      messages: messages,
      draft: draft,
      onSubmit: (text) {
        submissions.add(text);
        if (!accept) return false;
        draft.clear();
        messages.value = [...messages.value, Text('已发送 $text')];
        return true;
      },
    );
    await tester.drag(_transcriptScroll, const Offset(0, 400));
    await tester.pumpAndSettle();
    final before = _position(tester).pixels;
    await tester.enterText(find.byType(TextField), '主动消息');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(submissions, ['主动消息']);
    expect(draft.text, '主动消息');
    expect(_position(tester).pixels, before);
    expect(find.text('回到最新'), findsOneWidget);

    accept = true;
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(submissions, ['主动消息', '主动消息']);
    expect(draft.text, isEmpty);
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    expect(find.text('已发送 主动消息').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp 两倍字号与键盘下消息语义稳定且返回最新和发送可达', (tester) async {
    final draft = TextEditingController();
    await _pumpConversation(
      tester,
      messages: ValueNotifier(_messages()),
      draft: draft,
      narrow: true,
      onSubmit: (_) => true,
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(field.hitTestable(), findsOneWidget);
    for (final text in ['非空草稿', '继续编辑的草稿']) {
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(field),
        isSemantics(label: '消息', value: text, isTextField: true),
      );
    }
    expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));

    await tester.drag(_transcriptScroll, const Offset(0, 160));
    await tester.pumpAndSettle();
    final latest = find.widgetWithText(FilledButton, '回到最新');
    expect(latest.hitTestable(), findsOneWidget);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('底部发送栏按钮高度统一且底部对齐', (tester) async {
    await _pumpConversation(
      tester,
      messages: ValueNotifier(_messages(lines: 1)),
      draft: TextEditingController(),
      onSubmit: (_) => true,
    );
    final actionsBox = tester.getRect(find.byTooltip('快捷动作'));
    final expandBox = tester.getRect(find.byTooltip('展开草稿编辑器'));
    final sendBox = tester.getRect(find.byTooltip('发送'));
    expect(actionsBox.height, 36);
    expect(expandBox.height, 36);
    expect(sendBox.height, 36);
    expect(expandBox.bottom, actionsBox.bottom);
    expect(sendBox.bottom, actionsBox.bottom);
  });
}
