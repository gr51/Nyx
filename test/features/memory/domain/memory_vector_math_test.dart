// 验证余弦相似度、稳定 top-K、阈值和异常向量的防护。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_math.dart';

Float32List vector(List<double> values) => Float32List.fromList(values);

void main() {
  test('归一化返回单位向量且不修改输入', () {
    final values = [3.0, 4.0];
    final unit = MemoryVectorMath.normalize(values)!;
    expect(unit[0], closeTo(.6, 1e-6));
    expect(unit[1], closeTo(.8, 1e-6));
    expect(values, [3, 4]);
  });

  test('空、零、非有限及数值溢出的向量不能归一化', () {
    for (final values in <List<double>>[
      [],
      [0, 0],
      [double.nan, 1],
      [double.infinity],
      [1e300, 1e300],
    ]) {
      expect(MemoryVectorMath.normalize(values), isNull);
    }
  });

  test('平行、垂直、反向和维度不匹配的余弦结果正确', () {
    final x = vector([1, 0]);
    expect(MemoryVectorMath.cosine(x, vector([3, 0])), closeTo(1, 1e-6));
    expect(MemoryVectorMath.cosine(x, vector([0, 1])), 0);
    expect(MemoryVectorMath.cosine(x, vector([-1, 0])), closeTo(-1, 1e-6));
    expect(MemoryVectorMath.cosine(x, vector([1])), 0);
  });

  test('top-K 降序、同分稳定、过滤低于阈值和维度不匹配项', () {
    final items = <String, Float32List>{
      'low': vector([.6, .8]),
      'first': vector([1, 0]),
      'second': vector([2, 0]),
      'wrong-dims': vector([1]),
      'opposite': vector([-1, 0]),
    };
    final hits = MemoryVectorMath.topK(
      vector([1, 0]),
      items.keys,
      (id) => items[id]!,
      k: 2,
      threshold: .7,
    );
    expect(hits.map((hit) => hit.$1), ['first', 'second']);
  });

  test('top-K 为零时不返回命中', () {
    expect(
      MemoryVectorMath.topK(
        vector([1]),
        [
          vector([1]),
        ],
        (value) => value,
        k: 0,
      ),
      isEmpty,
    );
  });
}
