// 覆盖有限 Markdown 的代码保真、危险内容字面展示与资源预算回退。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_document.dart';

String shown(ChatMarkdownBlock block) => block.runs.map((run) => run.text).join();

void main() {
  test('emphasis nests and inline code stays opaque', () {
    final block = ChatMarkdownDocument.parse('**bold _nested_** and `**literal**`')!.blocks.single;
    expect(shown(block), 'bold nested and **literal**');
    final nested = block.runs.singleWhere((run) => run.text == 'nested');
    expect(nested.bold && nested.italic, isTrue);
    expect(block.runs.last.code, isTrue);
  });
  test('fences preserve payload including CRLF and trailing whitespace', () {
    final document = ChatMarkdownDocument.parse('before\n\n````html\r\n <script>x()</script>  \r\n```\r\n````\r\nafter')!;
    expect(document.blocks[1].kind, ChatMarkdownBlockKind.code);
    expect(document.blocks[1].text, ' <script>x()</script>  \r\n```\r\n');
    expect(shown(document.blocks.last), 'after');
  });
  test('unsupported HTML, links and images are never executable', () {
    const text = '<script>run()</script> ![image](https://example.test/a) [link](javascript:run())';
    expect(shown(ChatMarkdownDocument.parse(text)!.blocks.single), text);
  });
  test('length, line, block and inline budgets fail closed', () {
    expect(ChatMarkdownDocument.parse('x' * (ChatMarkdownDocument.maxCodeUnits + 1)), isNull);
    expect(ChatMarkdownDocument.parse('\n' * ChatMarkdownDocument.maxLines), isNull);
    expect(ChatMarkdownDocument.parse(List.filled(ChatMarkdownDocument.maxBlocks + 1, '- item').join('\n')), isNull);
    expect(ChatMarkdownDocument.parse('*x* ' * ChatMarkdownDocument.maxInlineTokens), isNull);
  });
}
