// 验证完整 HTML 文档识别边界、围栏处理和输入字节上限。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/frontend_document_detector.dart';

void main() {
  test('recognizes only complete root documents and an HTML code fence', () {
    const document = '<!doctype html><html><head></head><body>offline</body></html>';
    expect(detectFrontendDocument(document), document);
    expect(detectFrontendDocument('```html\n$document\n```'), document);
    expect(detectFrontendDocument('hello <html><body>x'), isNull);
    expect(detectFrontendDocument('<div><body>x</body></div>'), isNull);
    expect(detectFrontendDocument('<html><body>x</body></html> inline'), isNull);
    expect(detectFrontendDocument('```js\n$document\n```'), isNull);
    expect(detectFrontendDocument('<script>return true</script>'), isNull);
  });

  test('normalizes line endings but preserves document source', () {
    const document = '<html>\r\n<head></head>\r\n<body>x</body>\r\n</html>';
    expect(detectFrontendDocument('```HTML\r\n$document\r\n```'),
        '<html>\n<head></head>\n<body>x</body>\n</html>');
  });

  test('rejects oversized UTF-8 content with the bounded issue', () {
    expect(
      () => detectFrontendDocument('界' * (compatibilityMaxMessageBytes ~/ 2)),
      throwsA(isA<CompatibilityException>().having(
        (error) => error.issue, 'issue', CompatibilityIssue.inputTooLarge,
      )),
    );
  });
}
