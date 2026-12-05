// 验证生成入口和字节门禁共享的空白规范，不改动正文、缩进或既有换行形式。
import 'package:flutter_test/flutter_test.dart';

import '../../tool/generate_web_host.dart';

void main() {
  test('normalizes trailing whitespace on LF and final lines', () {
    expect(normalizePigeonOutput('one  \n \t\n\tline\t '), 'one\n\n\tline');
  });

  test('preserves CRLF while removing trailing whitespace', () {
    expect(normalizePigeonOutput('one \r\n\ttwo\t\r\n'), 'one\r\n\ttwo\r\n');
  });

  test('preserves Unicode, indentation, and interior whitespace', () {
    const source = '\t  中文🙂  text\tvalue\n';
    expect(normalizePigeonOutput(source), source);
  });

  test('normalization is idempotent and accepts empty output', () {
    const source = 'line \t\n\tindented \r\n';
    final normalized = normalizePigeonOutput(source);
    expect(normalizePigeonOutput(normalized), normalized);
    expect(normalizePigeonOutput(''), '');
  });
}
