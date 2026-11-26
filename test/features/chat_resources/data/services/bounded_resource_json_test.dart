// 验证共享资源解析器的精确深度、集合、重复键和脱敏数值错误契约。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/bounded_resource_json.dart';

void main() {
  test('depth is measured from the root and includes scalar leaves', () {
    expect(decodeBoundedResourceJson('{"a":[0]}', maxDepth: 2), {
      'a': [0],
    });
    expect(
      () => decodeBoundedResourceJson('{"a":[0]}', maxDepth: 1),
      throwsA(isA<ResourceJsonLimit>()),
    );
  });

  test('item limits apply to each object and array without a default cap', () {
    const source = '{"a":[1,2],"b":{"x":1,"y":2}}';
    expect(
      decodeBoundedResourceJson(source, maxDepth: 2, maxItems: 2),
      jsonDecode(source),
    );
    for (final oversized in [
      '{"a":[1,2,3]}',
      '{"a":{"x":1,"y":2,"z":3}}',
    ]) {
      expect(
        () => decodeBoundedResourceJson(
          oversized,
          maxDepth: 2,
          maxItems: 2,
        ),
        throwsA(isA<ResourceJsonLimit>()),
      );
      expect(
        decodeBoundedResourceJson(oversized, maxDepth: 2),
        jsonDecode(oversized),
      );
    }
  });

  test('decoded duplicate keys and malformed syntax remain format failures', () {
    for (final source in [
      r'{"a":1,"\u0061":2}',
      '{"a":[}',
      '{"a":1} trailing',
    ]) {
      expect(
        () => decodeBoundedResourceJson(source, maxDepth: 8),
        throwsFormatException,
      );
    }
  });

  test('nonfinite failures remain FormatException and carry no source text', () {
    for (final number in ['1e999', '-1e999']) {
      expect(
        () => decodeBoundedResourceJson(
          '{"secret-source":$number}',
          maxDepth: 1,
        ),
        throwsA(isA<ResourceJsonNonFinite>()
            .having((error) => error.source, 'source', isNull)
            .having((error) => error.toString(), 'description',
                isNot(contains('secret-source')))),
      );
    }
  });
}
