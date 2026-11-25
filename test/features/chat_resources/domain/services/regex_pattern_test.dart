// 验证查找式的解读：斜杠写法拆出标志、裸写法只替换首处、不支持的标志报错，以及按原文转义。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';

void main() {
  test('a slashed pattern carries its flags', () {
    final pattern = RegexPattern.parse(r'/a\/b/gimsu');
    expect(pattern.source, r'a\/b');
    expect([
      pattern.global,
      pattern.ignoreCase,
      pattern.multiLine,
      pattern.dotAll,
      pattern.unicode,
    ], everyElement(isTrue));

    final plain = RegexPattern.parse('/abc/');
    expect(plain.source, 'abc');
    expect(plain.global, isFalse);
    expect(plain.ignoreCase, isFalse);
  });

  test('anything else is the expression itself and replaces once', () {
    for (final written in [
      'abc',
      'a/b',
      '/',
      '//',
      // A leading slash alone does not form a delimited pattern.
    ]) {
      final pattern = RegexPattern.parse(written);
      expect(pattern.source, written, reason: written);
      expect(pattern.global, isFalse, reason: written);
    }
  });

  test('unknown and duplicate slash flags are rejected', () {
    for (final written in ['/cat/z', '/abc/gg', '/abc/g i', '/path/to']) {
      expect(() => RegexPattern.parse(written), throwsFormatException);
      expect(RegexPattern.isValid(written), isFalse);
    }
  });

  test('flags of other engines are refused, not ignored', () {
    for (final written in ['/a/x', '/a/gU', '/a/J', '/a/gy', '/a/v']) {
      expect(() => RegexPattern.parse(written), throwsFormatException);
      expect(RegexPattern.isValid(written), isFalse);
    }
  });

  test('validity is that of the expression', () {
    expect(RegexPattern.isValid(r'/(\d+)-(?<tail>\w+)/g'), isTrue);
    expect(RegexPattern.isValid('plain'), isTrue);
    expect(RegexPattern.isValid(''), isFalse);
    expect(RegexPattern.isValid('/(/g'), isFalse);
    expect(RegexPattern.isValid('[a'), isFalse);
  });

  test('compiling honours the flags', () {
    expect(RegexPattern.parse('/a.b/is').compile().hasMatch('A\nB'), isTrue);
    expect(RegexPattern.parse('/a.b/').compile().hasMatch('A\nB'), isFalse);
    expect(RegexPattern.parse('/^b/m').compile().allMatches('a\nb').length, 1);
  });

  test('escaped text matches itself and nothing else', () {
    const text =
        r'a.b*c+d?e^f$g{h}i[j]k(l)m|n/o\p'
        '\n\t';
    final expression = RegExp(escapeForRegex(text));
    expect(expression.stringMatch(text), text);
    expect(RegExp(escapeForRegex('a.b')).hasMatch('axb'), isFalse);
  });
}
