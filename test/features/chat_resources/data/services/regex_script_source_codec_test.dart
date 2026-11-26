// 验证不透明正则来源 JSON 的结构、字节、深度和集合边界及错误分类。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/bounded_resource_json.dart';
import 'package:nyx/features/chat_resources/data/services/regex_script_source_codec.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_script_source.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';

RegexScriptSource _source(String document) => RegexScriptSource(
  document: document,
  fallbackName: '规则',
);

String _repeat(String value, int count) => List.filled(count, value).join();

String _document({String nested = 'null'}) =>
    '{"findRegex":"a","replaceString":"b","future":$nested}';

String _arrays(int count) => '${_repeat('[', count)}null${_repeat(']', count)}';

void main() {
  test('source byte limit counts UTF-8 and accepts exact boundary', () {
    const prefix = '{"findRegex":"a","replaceString":"b","future":"';
    const suffix = '"}';
    final available = ResourceCatalogLimits.regexSourceBytes -
        utf8.encode('$prefix$suffix').length;
    final content =
        '${_repeat('值', available ~/ 3)}'
        '${_repeat('x', available % 3)}';
    final exact = _source('$prefix$content$suffix');
    expect(
      utf8.encode(exact.document).length,
      ResourceCatalogLimits.regexSourceBytes,
    );
    expect(readRegexScriptSource(exact)['findRegex'], 'a');
    expect(
      () => readRegexScriptSource(_source('${exact.document} ')),
      throwsA(isA<ResourceJsonLimit>()),
    );
    expect(
      () => readRegexScriptSource(
        _source(_repeat(' ', ResourceCatalogLimits.regexSourceBytes + 1)),
      ),
      throwsA(isA<ResourceJsonLimit>()),
    );
  });

  test('nested structures accept the maximum depth and reject one more', () {
    final allowed = _document(
      nested: _arrays(ResourceCatalogLimits.regexSourceDepth - 1),
    );
    expect(readRegexScriptSource(_source(allowed))['findRegex'], 'a');
    final tooDeep = _document(
      nested: _arrays(ResourceCatalogLimits.regexSourceDepth),
    );
    expect(
      () => readRegexScriptSource(_source(tooDeep)),
      throwsA(isA<ResourceJsonLimit>()),
    );
  });

  test('each container accepts its item limit and rejects the next item', () {
    final fit = _document(
      nested: '[${List.filled(ResourceCatalogLimits.regexSourceItems, '0').join(',')}]',
    );
    expect(readRegexScriptSource(_source(fit))['findRegex'], 'a');
    final over = _document(
      nested: '[${List.filled(ResourceCatalogLimits.regexSourceItems + 1, '0').join(',')}]',
    );
    expect(
      () => readRegexScriptSource(_source(over)),
      throwsA(isA<ResourceJsonLimit>()),
    );
    final object = <String, Object?>{
      for (var index = 0; index < ResourceCatalogLimits.regexSourceItems; index++)
        '$index': null,
    };
    final decoded = readRegexScriptSource(
      _source(_document(nested: jsonEncode(object))),
    );
    expect(decoded['findRegex'], 'a');
    object['extra'] = null;
    expect(
      () => readRegexScriptSource(
        _source(_document(nested: jsonEncode(object))),
      ),
      throwsA(isA<ResourceJsonLimit>()),
    );
  });

  test('invalid JSON exceptions never contain source text', () {
    const secret = 'secret-source-value';
    expect(
      () => readRegexScriptSource(_source('{"findRegex":"$secret",')),
      throwsA(
        isA<FormatException>().having(
          (error) => error.toString(),
          'redacted description',
          isNot(contains(secret)),
        ),
      ),
    );
  });

  test('duplicate decoded keys, invalid JSON and nonfinite numbers are refused', () {
    for (final document in [
      '{"findRegex":"a","replaceString":"b","x":1,"\\u0078":2}',
      '{"findRegex":"a","replaceString":"b","future":1e999}',
      '{"findRegex":"a","replaceString":"b"',
      '[]',
    ]) {
      expect(
        () => readRegexScriptSource(_source(document)),
        throwsFormatException,
      );
    }
  });

  test('pattern, replacement and trim limits are enforced', () {
    for (final document in [
      jsonEncode({
        'findRegex': _repeat('a', ResourceCatalogLimits.pattern + 1),
        'replaceString': '',
      }),
      jsonEncode({
        'findRegex': 'a',
        'replaceString': _repeat('b', ResourceCatalogLimits.replacement + 1),
      }),
      jsonEncode({
        'findRegex': 'a', 'replaceString': '',
        'trimStrings': List.filled(ResourceCatalogLimits.trimStrings + 1, 'x'),
      }),
      jsonEncode({
        'findRegex': 'a', 'replaceString': '',
        'trimStrings': [_repeat('x', ResourceCatalogLimits.trimString + 1)],
      }),
    ]) {
      expect(
        () => readRegexScriptSource(_source(document)),
        throwsA(isA<ResourceJsonLimit>()),
      );
    }
  });
}
