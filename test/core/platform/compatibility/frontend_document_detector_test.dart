// 验证完整 HTML 文档识别边界、围栏处理和输入字节上限。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/frontend_document_detector.dart';

void main() {
  test('extracts all eligible fences in source order without merging DOMs', () {
    const first = '<div>fragment first</div>';
    const second = '<html><body>second</body></html>';
    final documents = detectFrontendDocuments(
      '正文\n```html\n$first\n```\n中间正文\n'
      '```js\n$second\n```\n~~~html\n$second\n~~~\n结尾正文',
      extractFromMessage: true,
    );
    expect(documents, hasLength(2));
    expect(documents.first, contains(first));
    expect(documents.first, isNot(contains('second')));
    expect(documents.last, second);
    expect(
      detectFrontendDocument('```html\n$first\n```\n```html\n$second\n```'),
      documents.first,
    );
    expect(detectFrontendDocument('```html\n$second'), isNull);
  });

  test(
    'opaque fences keep nested examples inert and require a real closer',
    () {
      const hidden = '<html><body>hidden</body></html>';
      const first = '<html><body>one\n~~~\n</body></html>';
      const second = '<html><body>two</body></html>';
      expect(
        detectFrontendDocuments(
          '````example+text title="demo"\n'
          '```html\n$hidden\n```\n'
          '~~~~\n````` \t\n'
          '   ~~~~ HTML title="one"\n$first\n'
          '  ~~~~~ \t\n'
          '    ```html\n$hidden\n    ```\n'
          '```html\n$second\n```\n'
          '```html\n$hidden\n``` extra',
        ),
        [first, second],
      );
    },
  );

  test('adjacent or nested raw roots cannot become a single frame', () {
    const first = '<html><body>first</body></html>';
    const second = '<!doctype html><html><body>second</body></html>';
    const nested = '<html><body><html><body>nested</body></html></body></html>';
    for (final ambiguous in ['$first\n$second', nested]) {
      expect(detectFrontendDocuments(ambiguous), isEmpty);
      expect(
        detectFrontendDocuments(
          '```html\n$ambiguous\n```\n```html\n$second\n```',
        ),
        [second],
      );
    }
    expect(detectFrontendDocuments('$first\n```html\n$second\n```'), isEmpty);
    expect(
      detectFrontendDocuments('<!doctype html PUBLIC ">$first">$second'),
      isEmpty,
    );
  });

  test('root markers in comments, attributes and raw text are not tags', () {
    const document =
        '<html lang="zh" data-example="</html>"><head>'
        '<script>const example = "<html><body>x</body></html>";</script>'
        '</head><body><!-- <html></html> --><textarea>'
        '<html><body>literal</body></html>'
        '</textarea></body></html>';
    expect(detectFrontendDocument(document), document);
    for (final falseBody in [
      '<!-- <head></head> -->',
      '<script>const example = "<body>fake</body>";</script>',
      '<template><body>fake</body></template>',
      '<div data-example="<body>fake</body>"></div>',
    ]) {
      expect(detectFrontendDocument('<html>$falseBody</html>'), isNull);
    }
    expect(
      detectFrontendDocument(
        '<div data-style="color:red"><details>plain</details></div>',
      ),
      isNull,
    );
    expect(
      detectFrontendDocument(
        '```html\n<script>const example = "<div>fake</div>";</script>\n```',
      ),
      isNull,
    );
  });

  test('standalone styled markup does not absorb a following fenced block', () {
    const raw =
        '<style>p{color:red}</style><div><pre>\n'
        '```html\n<p>markup example</p>\n```\n'
        '</pre></div>';
    const fenced = '<div>separate frame</div>';
    expect(detectFrontendDocument(raw), contains(raw));
    final documents = detectFrontendDocuments(
      '$raw\n```html\n$fenced\n```\n<p>ordinary source</p>',
    );
    expect(documents.single, contains(fenced));
    expect(documents.single, isNot(contains('markup example')));
    expect(
      detectFrontendDocuments(
        '<!--\n```html\n$fenced\n```\n-->\n'
        '<script>const example = "\n~~~html\n$fenced\n~~~\n";</script>',
      ),
      isEmpty,
    );
  });

  test('multi-document extraction keeps frame count and UTF-8 budgets', () {
    const card = '<html><body>卡</body></html>';
    expect(
      detectFrontendDocuments(
        List.filled(16, '```html\n$card\n```').join('\n'),
      ),
      hasLength(16),
    );
    expect(
      () => detectFrontendDocuments(
        List.filled(17, '```html\n$card\n```').join('\n'),
      ),
      throwsA(isA<CompatibilityException>()),
    );
    // 包壳前可扫描，包壳后五份独立文档超过合计预算。
    final large = '<p>${'x' * 209673}</p>';
    expect(
      () => detectFrontendDocuments(
        List.filled(5, '```html\n$large\n```').join('\n'),
        extractFromMessage: true,
      ),
      throwsA(_inputTooLarge),
    );
  });

  test('recognizes only complete root documents and an HTML code fence', () {
    const document =
        '<!doctype html><html><head></head><body>offline</body></html>';
    expect(detectFrontendDocument(document), document);
    expect(detectFrontendDocument('```html\n$document\n```'), document);
    expect(detectFrontendDocument('hello <html><body>x'), isNull);
    expect(detectFrontendDocument('<div><body>x</body></div>'), isNull);
    expect(
      detectFrontendDocument('<html><body>x</body></html> inline'),
      isNull,
    );
    expect(detectFrontendDocument('```js\n$document\n```'), isNull);
    expect(detectFrontendDocument('<script>return true</script>'), isNull);
  });

  test('recognizes attributed doctypes and structured ST HTML fragments', () {
    const document =
        '<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN"><html lang="zh-CN">'
        '<head></head><body>卡片</body></html>';
    expect(detectFrontendDocument(document), document);

    const body = '<body><div>角色卡</div></body>';
    final wrappedBody = detectFrontendDocument('```\n$body\n```');
    expect(wrappedBody, contains('</head><body><div>角色卡</div></body></html>'));

    const styled = '<style>.p5w{color:red}</style><div class="p5w">手机界面</div>';
    expect(detectFrontendDocument('```\n$styled\n```'), contains(styled));
    expect(detectFrontendDocument('<div class="p5w">$styled</div>'), isNotNull);

    const status =
        '<div style="color:red"><details class="rvr-upd">'
        '<summary>状态</summary><p>在线</p></details></div>';
    expect(detectFrontendDocument(status), isNotNull);
  });

  test('does not promote ordinary inline or unlabeled fenced HTML', () {
    expect(detectFrontendDocument('<div>ordinary inline HTML</div>'), isNull);
    expect(
      detectFrontendDocument('```\n<div>ordinary fenced HTML</div>\n```'),
      isNull,
    );
    expect(detectFrontendDocument('```\n<script>run()</script>\n```'), isNull);
  });

  test('normalizes line endings but preserves document source', () {
    const document = '<html>\r\n<head></head>\r\n<body>x</body>\r\n</html>';
    expect(
      detectFrontendDocument('```HTML\r\n$document\r\n```'),
      '<html>\n<head></head>\n<body>x</body>\n</html>',
    );
    const mixed =
        '前言🦉\r~~~html\r\n<html>\r<body>字\u2028🦉</body>\n</html>\r~~~';
    expect(
      detectFrontendDocument(mixed),
      '<html>\n<body>字\u2028🦉</body>\n</html>',
    );
    expect(detectFrontendDocuments('正文\u2028~~~html\n$document\n~~~'), isEmpty);
  });

  test(
    'long prose can contain a small card without raising the frame limit',
    () {
      const card = '<html><body>小卡片</body></html>';
      final prose = '故事' * 50000;
      expect(
        detectFrontendDocument(
          '$prose <role>仍是正文</role>',
          extractFromMessage: true,
        ),
        isNull,
      );
      expect(
        detectFrontendDocument(
          '$prose\n```html\n$card\n```',
          extractFromMessage: true,
        ),
        card,
      );
      expect(
        () => detectFrontendDocument(
          '<html><body>${'故事' * 200000}</body></html>',
          extractFromMessage: true,
        ),
        throwsA(
          isA<CompatibilityException>().having(
            (error) => error.issue,
            'issue',
            CompatibilityIssue.inputTooLarge,
          ),
        ),
      );
    },
  );

  test('rejects oversized UTF-8 content with the bounded issue', () {
    expect(
      () => detectFrontendDocument('界' * (compatibilityMaxMessageBytes ~/ 2)),
      throwsA(
        isA<CompatibilityException>().having(
          (error) => error.issue,
          'issue',
          CompatibilityIssue.inputTooLarge,
        ),
      ),
    );
  });

  test('byte limits include four-byte Unicode and never render a prefix', () {
    const shell = '<html><body></body></html>';
    final emoji = '🦉' * ((compatibilityMaxMessageBytes - shell.length) ~/ 4);
    final remainder = (compatibilityMaxMessageBytes - shell.length) % 4;
    final exact = '<html><body>$emoji${'x' * remainder}</body></html>';
    expect(detectFrontendDocument(exact), exact);
    expect(
      () => detectFrontendDocument(
        '<html><body>$emoji${'x' * (remainder + 1)}</body></html>',
        extractFromMessage: true,
      ),
      throwsA(_inputTooLarge),
    );

    final prose = '🦉' * (1024 * 1024 ~/ 4);
    expect(
      detectFrontendDocuments('提到 <html> $prose', extractFromMessage: true),
      isEmpty,
    );
    expect(
      () => detectFrontendDocuments(
        '~~~ html note\n$shell\n~~~\n$prose',
        extractFromMessage: true,
      ),
      throwsA(_inputTooLarge),
    );
  });
}

final _inputTooLarge = isA<CompatibilityException>().having(
  (error) => error.issue,
  'issue',
  CompatibilityIssue.inputTooLarge,
);
