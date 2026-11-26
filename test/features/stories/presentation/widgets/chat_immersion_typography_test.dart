// 验证聊天正文的语义微排版（引号对白高对比色与斜体动作柔和色）、跳过流式与无障碍，以及纯色背景零模糊优化。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_header.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

void main() {
  testWidgets('applies theme quoteColor and emColor to dialogue quotes and italics', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.parchment),
        home: const Scaffold(
          body: ChatMarkdownBody('*轻轻推开门*，她低声说：「今夜风很大。」'),
        ),
      ),
    );
    final rich = tester.widget<Text>(find.byType(Text));
    final root = rich.textSpan! as TextSpan;
    final spans = root.children!.cast<TextSpan>();
    expect(
      spans.any(
        (span) =>
            span.text == '轻轻推开门' &&
            span.style?.fontStyle == FontStyle.italic &&
            span.style?.color == NyxTheme.parchment.emColor,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (span) =>
            span.text == '「今夜风很大。」' &&
            span.style?.color == NyxTheme.parchment.quoteColor,
      ),
      isTrue,
    );
  });

  testWidgets('skips BackdropFilter on ChatHeader when background is plain', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: ChatHeader(
            title: '测试会话',
            onOpenHistory: () {},
            onOpenSessionContext: () {},
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('测试会话'), findsOneWidget);
  });
}
