// 验证向量参数版本化保存、旧记忆兼容和严格字段/边界校验。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_settings.dart';

Uint8List jsonBytes(Object value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

void main() {
  test('默认仍写 v1，旧设置迁移得到向量默认值', () {
    final bytes = MemoryMapper.encodeSettings(const MemorySettings());
    final map = jsonDecode(utf8.decode(bytes)) as Map;
    expect(map['version'], 1);
    expect(map, isNot(contains('vector')));
    expect(MemoryMapper.decodeSettings(bytes).vector.isDefault, isTrue);
  });

  test('自定义向量设置写 v2 并完整往返', () {
    const vector = MemoryVectorSettings(
      enabled: false,
      topK: 7,
      similarityPercent: 63,
      maxTokens: 900,
    );
    final bytes = MemoryMapper.encodeSettings(
      const MemorySettings(vector: vector),
    );
    expect((jsonDecode(utf8.decode(bytes)) as Map)['version'], 2);
    final decoded = MemoryMapper.decodeSettings(bytes).vector;
    expect(decoded.enabled, isFalse);
    expect(decoded.topK, 7);
    expect(decoded.similarityPercent, 63);
    expect(decoded.maxTokens, 900);
  });

  test('非法 top-K、阈值或注入预算不能保存', () {
    for (final vector in [
      const MemoryVectorSettings(topK: 0),
      const MemoryVectorSettings(topK: 21),
      const MemoryVectorSettings(similarityPercent: -1),
      const MemoryVectorSettings(similarityPercent: 101),
      const MemoryVectorSettings(maxTokens: -1),
      const MemoryVectorSettings(maxTokens: 4097),
    ]) {
      expect(
        () => MemoryMapper.encodeSettings(MemorySettings(vector: vector)),
        throwsFormatException,
      );
    }
  });

  test('v2 向量对象拒绝未知字段与错误类型', () {
    final bytes = MemoryMapper.encodeSettings(
      const MemorySettings(vector: MemoryVectorSettings(topK: 5)),
    );
    for (final replacement in [
      {
        'enabled': true,
        'topK': 5,
        'similarityPercent': 25,
        'maxTokens': 600,
        'unknown': true,
      },
      {'enabled': true, 'topK': '5', 'similarityPercent': 25, 'maxTokens': 600},
    ]) {
      final map = (jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>)
        ..['vector'] = replacement;
      expect(
        () => MemoryMapper.decodeSettings(jsonBytes(map)),
        throwsFormatException,
      );
    }
  });
}
