// 覆盖 Markdown 的搜索、流式与无障碍原文回退以及显式代码复制。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_search_text.dart';

Future<void> pump(WidgetTester tester, Widget child, {bool accessible = false}) => tester.pumpWidget(MaterialApp(
  theme: buildNyxTheme(NyxTheme.paperInk),
  home: Scaffold(body: MediaQuery(data: MediaQueryData(accessibleNavigation: accessible),
    child: SizedBox(width: 320, child: child))),
));

void main() {
  testWidgets('search, streaming and accessibility use literal display text', (tester) async {
    const source = '**literal**\n\n```js\nrun();\n```';
    for (final child in [const ChatSearchModeScope(child: ChatMarkdownBody(source)),
      const ChatMarkdownBody(source, isStreaming: true)]) {
      await pump(tester, child);
      expect(find.byType(ChatSearchText), findsOneWidget);
      expect(find.text(source), findsOneWidget);
      expect(find.byTooltip('复制代码'), findsNothing);
    }
    await pump(tester, const ChatMarkdownBody(source), accessible: true);
    expect(find.byType(ChatSearchText), findsOneWidget);
  });
  testWidgets('code copy preserves exact payload and is explicit', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    const code = '  <script>run()</script>  \r\n';
    await pump(tester, const ChatMarkdownBody('```html\r\n$code```'));
    expect(copied, isNull);
    await tester.tap(find.byTooltip('复制代码'));
    await tester.pump();
    expect(copied, code);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('embedded HTML styles are hidden and simple layout is readable', (tester) async {
    const source =
        '<div class="p5w"><style>.p5w,.p5me{font-family:serif}</style>'
        '<div class="p5d"><span>4/11</span><br><b>放学后</b></div></div>';
    await pump(tester, const ChatMarkdownBody(source));
    expect(find.textContaining('4/11'), findsOneWidget);
    expect(find.textContaining('放学后'), findsOneWidget);
    expect(find.textContaining('.p5w'), findsNothing);
    expect(find.textContaining('<div'), findsNothing);
  });

  testWidgets('HTML-looking prose and code remain literal without an outside style block', (tester) async {
    const source = 'Use <UpdateVariable> and `List<String>` here.';
    await pump(tester, const ChatMarkdownBody(source));
    expect(find.textContaining('<UpdateVariable>'), findsOneWidget);
    expect(find.textContaining('List<String>'), findsOneWidget);

    const fenced = '```html\n<style>.p5w{color:red}</style>\n```';
    await pump(tester, const ChatMarkdownBody(fenced));
    expect(find.textContaining('<style>'), findsOneWidget);
    expect(find.textContaining('.p5w{color:red}'), findsOneWidget);
  });

  testWidgets('inline code is preserved while surrounding styled HTML is cleaned', (tester) async {
    const source =
        '<style>.phone{color:red}</style><div>Read `<div>literal</div>` now.</div>';
    await pump(tester, const ChatMarkdownBody(source));
    expect(find.textContaining('Read'), findsOneWidget);
    expect(find.textContaining('<div>literal</div>'), findsOneWidget);
    expect(find.textContaining('.phone'), findsNothing);
  });
}
