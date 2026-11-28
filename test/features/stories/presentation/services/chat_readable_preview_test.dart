// 验证阅读层不暴露整页源码，也不修改用户原文和普通代码示例。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/stories/presentation/services/chat_readable_preview.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

void main() {
  test('完整卡片替换为阅读提示并保留围栏外的故事', () {
    const html =
        '<!DOCTYPE html>\n<html lang="zh-CN"><head></head><body>界面<script>run()</script></body></html>';
    const source = '剧情开始\n```html\n$html\n```\n剧情继续';
    expect(readableCharacterCardText(source), '剧情开始\n$embeddedCardText\n剧情继续');
    expect(readableCharacterCardText(html), embeddedCardText);
    expect(source, contains('run()'));
  });
  test('保留普通代码示例与未闭合围栏', () {
    for (final source in [
      '```html\n<div>示例</div>\n```',
      '```js\n<html><body>x</body></html>\n```',
      '```html\n<html><body>x</body></html>',
      'List<String> 与 a < b',
    ]) {
      expect(readableCharacterCardText(source), source);
    }
  });
  test('按原序折叠多个可运行文档，保留正文和普通 HTML 示例', () {
    const interactive = '<div><button>交互</button><script>run()</script></div>';
    const full = '<html><body>界面</body></html>';
    const example = '```html\n<div>示例</div>\n```';
    const source =
        '前文\n```html\n$interactive\n```\n中段\n'
        '~~~html\n$full\n~~~\n$example\n结尾';
    expect(
      readableCharacterCardText(source),
      '前文\n$embeddedCardText\n中段\n$embeddedCardText\n$example\n结尾',
    );
    expect(readableChatHistoryPreview(source), '前文 内嵌卡片');
    expect(
      readableCharacterCardText('```js\n$interactive\n```'),
      '```js\n$interactive\n```',
    );
  });

  test('摘要遇到超过前缀预算的 HTML 卡不显示源码', () {
    final source = '开头\n```html\n<html><body>${'源码' * 4096}</body></html>\n```';
    expect(readableChatHistoryPreview(source), '开头 内嵌卡片');
    expect(
      readableChatHistoryPreview('先读\n```html\n<div>例子</div>\n```'),
      contains('例子'),
    );
  });

  test('列表去控制标记但保留剧情文字', () {
    expect(
      readableChatHistoryPreview(
        '<!--配置--><character_init>remove</character_init>\n<start>欢迎</start>',
      ),
      '欢迎',
    );
    expect(
      readableChatHistoryPreview('## 标题\n**剧情**\n<content>继续</content>'),
      '标题 剧情 继续',
    );
    expect(
      readableChatHistoryPreview('<!DOCTYPE html><html><body>卡片</body></html>'),
      '内嵌卡片',
    );
    expect(readableChatHistoryPreview('List<String>'), 'List<String>');
  });
  testWidgets('多块卡片的交互源码默认隐藏且可主动展开', (tester) async {
    const source =
        '剧情开始\n```html\n<div><button>交互</button>'
        '<script>window.fragmentCode=1;</script></div>\n```\n剧情继续'
        '\n~~~html\n<html><body>第二页</body></html>\n~~~';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatMarkdownBody(source, collapseHtmlCard: true),
          ),
        ),
      ),
    );
    expect(find.textContaining('剧情开始'), findsOneWidget);
    expect(find.textContaining('剧情继续'), findsOneWidget);
    expect(find.textContaining('window.fragmentCode'), findsNothing);
    expect(find.text('查看卡片源码'), findsOneWidget);
    await tester.tap(find.text('查看卡片源码'));
    await tester.pumpAndSettle();
    expect(find.textContaining('window.fragmentCode'), findsWidgets);
  });

  testWidgets('卡片源码按需展开而普通代码默认显示', (tester) async {
    const source =
        '<html><head></head><body><script>window.marker=1;</script>hello</body></html>';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ChatMarkdownBody(source, collapseHtmlCard: true)),
      ),
    );
    expect(find.text(embeddedCardText), findsOneWidget);
    expect(find.textContaining('window.marker'), findsNothing);
    await tester.tap(find.text('查看卡片源码'));
    await tester.pumpAndSettle();
    expect(find.textContaining('window.marker'), findsWidgets);
  });
}
