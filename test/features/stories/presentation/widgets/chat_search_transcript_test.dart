// 验证会话搜索的无匹配、跨消息导航、当前高亮、长历史定位及窄屏操作。
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_search_text.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_search_transcript.dart';
import 'package:nyx/features/stories/presentation/widgets/in_chat_search_bar.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_galgame_stage.dart';

Finder get _input => find.descendant(
  of: find.byType(InChatSearchBar),
  matching: find.byType(TextField),
);

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(_input, query);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

IconButton _button(WidgetTester tester, String tooltip) =>
    tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == tooltip,
      ),
    );

Finder get _highlight => find.descendant(
  of: find.descendant(
    of: find.byType(ChatSearchScope),
    matching: find.byType(ChatSearchText),
  ),
  matching: find.byType(RichText),
);

TextSpan _highlightSpan(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(
      of: find.descendant(
        of: find.byType(ChatSearchScope),
        matching: find.byType(ChatSearchText),
      ),
      matching: find.byType(Text),
    ),
  );
  return (text.textSpan as TextSpan).children![1] as TextSpan;
}

Future<void> _pump(
  WidgetTester tester, {
  List<Widget> messages = const [
    ChatDialogueMessage(body: '第一条星光', isUser: true),
    ChatDialogueMessage(body: '第二条星光和星光', isUser: false),
  ],
  NyxLayoutMode mode = NyxLayoutMode.bubble,
  bool narrow = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = narrow
      ? const Size(320, 640)
      : const Size(360, 800);
  tester.platformDispatcher.textScaleFactorTestValue = narrow ? 2 : 1;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  var open = true;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk.copyWith(layoutMode: mode)),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => ChatConversation(
            header: const SizedBox(height: 48),
            messages: messages,
            emptyState: const Text('空对话'),
            searchOpen: open,
            onCloseSearch: () => setState(() => open = false),
            onOpenActions: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no matches disables navigation and announces the result', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    await _search(tester, '不存在');
    expect(find.text('无匹配'), findsOneWidget);
    expect(find.bySemanticsLabel('无匹配'), findsOneWidget);
    expect(_button(tester, '上一个匹配').onPressed, isNull);
    expect(_button(tester, '下一个匹配').onPressed, isNull);
    expect(find.byType(ChatSearchScope), findsNothing);
    semantics.dispose();
  });

  for (final mode in NyxLayoutMode.values) {
    testWidgets('navigates occurrences and closes search in ${mode.name}', (
      tester,
    ) async {
      await _pump(tester, mode: mode);
      await _search(tester, '星光');
      expect(find.text('1/3'), findsOneWidget);
      expect(_button(tester, '上一个匹配').onPressed, isNull);
      expect(_highlightSpan(tester).text, '星光');
      expect(_highlightSpan(tester).style!.backgroundColor, isNotNull);
      expect(tester.widget<RichText>(_highlight).text.toPlainText(), '第一条星光');

      await tester.tap(find.byTooltip('下一个匹配'));
      await tester.pumpAndSettle();
      expect(find.text('2/3'), findsOneWidget);
      expect(
        tester
            .widget<ChatSearchScope>(find.byType(ChatSearchScope))
            .match
            .start,
        3,
      );
      expect(
        tester.widget<RichText>(_highlight).text.toPlainText(),
        '第二条星光和星光',
      );
      await tester.tap(find.byTooltip('下一个匹配'));
      await tester.pumpAndSettle();
      expect(find.text('3/3'), findsOneWidget);
      expect(
        tester
            .widget<ChatSearchScope>(find.byType(ChatSearchScope))
            .match
            .start,
        6,
      );
      expect(_button(tester, '下一个匹配').onPressed, isNull);
      await tester.tap(find.byTooltip('上一个匹配'));
      await tester.pumpAndSettle();
      expect(find.text('2/3'), findsOneWidget);

      await _search(tester, '第一条');
      expect(find.text('1/1'), findsOneWidget);
      await _search(tester, '');
      expect(find.byType(ChatSearchScope), findsNothing);
      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pumpAndSettle();
      expect(find.byType(InChatSearchBar), findsNothing);
      expect(find.byType(ChatSearchScope), findsNothing);
      if (mode == NyxLayoutMode.galgame) {
        expect(find.byType(NyxGalgameStage), findsOneWidget);
      } else {
        expect(find.text('第一条星光'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'locates distant results lazily and reveals a range within a long message',
    (tester) async {
      final longBody = '${List.filled(160, '长段落').join('\n')}\n目标';
      await _pump(
        tester,
        messages: [
          for (var index = 0; index < 300; index++)
            ChatDialogueMessage(
              body: index == 280 ? longBody : '历史 $index',
              isUser: index.isEven,
            ),
        ],
      );
      await _search(tester, '目标');
      expect(find.text('1/1'), findsOneWidget);
      expect(find.byType(ChatDialogueMessage).evaluate().length, lessThan(25));
      final paragraph = tester.renderObject<RenderParagraph>(_highlight);
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: longBody.length - 2,
              extentOffset: longBody.length,
            ),
          )
          .first;
      final hit = paragraph.localToGlobal(box.toRect().center);
      final viewport = tester.getRect(
        find.descendant(
          of: find.byType(ChatSearchTranscript),
          matching: find.byType(CustomScrollView),
        ),
      );
      expect(viewport.contains(hit), isTrue);
      expect(tester.widget<RichText>(_highlight).text.toPlainText(), longBody);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow large text and keyboard keep navigation operable', (
    tester,
  ) async {
    await _pump(tester, narrow: true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    await _search(tester, '星光');
    expect(find.byTooltip('下一个匹配').hitTestable(), findsOneWidget);
    expect(find.byTooltip('关闭搜索').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('下一个匹配'));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty conversation can search and clear without exceptions', (
    tester,
  ) async {
    await _pump(tester, messages: const []);
    await _search(tester, '星光');
    expect(find.text('无匹配'), findsOneWidget);
    expect(find.text('空对话'), findsOneWidget);
    await _search(tester, '   ');
    expect(find.text('无匹配'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
