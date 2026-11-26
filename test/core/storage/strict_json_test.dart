// 覆盖严格 JSON 的重复键、嵌套、字节边界及精确字段校验。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/strict_json.dart';

void main() {
  Object? decode(String text, {int maxBytes = 1024, int maxDepth = 16}) =>
      decodeStrictJson(utf8.encode(text), maxBytes: maxBytes, maxDepth: maxDepth);

  test('duplicate keys including escaped spelling are rejected', () {
    for (final text in [
      '{"a":1,"a":2}',
      r'{"a":1,"\u0061":2}',
      '{"outer":{"x":1,"x":2}}',
      '{"a": [1, 2}',
    ]) {
      expect(() => decode(text), throwsFormatException);
    }
    expect(decode('{"a":{"x":1},"b":{"x":2}}'), isA<Map>());
  });

  test('strings do not count as containers and size and nesting are bounded', () {
    expect(decode(r'{"text":"{[\"quoted\"]}"}'), isA<Map>());
    expect(() => decode('[[[0]]]', maxDepth: 2), throwsFormatException);
    expect(() => decode('"你好"', maxBytes: 4), throwsFormatException);
    expect(() => decode(''), throwsFormatException);
  });

  test('strict objects reject missing and extra keys', () {
    expect(strictObject(decode('{"v":1}'), {'v'})['v'], 1);
    expect(() => strictObject(decode('{"v":1}'), {'v', 'x'}), throwsFormatException);
    expect(() => strictObject(decode('{"v":1,"x":2}'), {'v'}), throwsFormatException);
  });
}
