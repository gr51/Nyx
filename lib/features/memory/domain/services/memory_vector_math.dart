// 提供纯 Dart 的向量归一化、余弦相似度和带阈值的 top-K 排序。
import 'dart:math' as math;
import 'dart:typed_data';

abstract final class MemoryVectorMath {
  /// 返回单位长度副本；零向量或含非有限值时返回 null。
  static Float32List? normalize(List<double> values) {
    if (values.isEmpty) return null;
    var sum = 0.0;
    for (final v in values) {
      if (!v.isFinite) return null;
      sum += v * v;
    }
    if (!sum.isFinite || sum == 0) return null;
    final inverse = 1 / math.sqrt(sum);
    final result = Float32List(values.length);
    for (var i = 0; i < values.length; i++) {
      result[i] = values[i] * inverse;
    }
    return result;
  }

  static double cosine(Float32List a, Float32List b) {
    if (a.length != b.length || a.isEmpty) return 0;
    var dot = 0.0;
    var na = 0.0;
    var nb = 0.0;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      dot += x * y;
      na += x * x;
      nb += y * y;
    }
    if (na == 0 || nb == 0) return 0;
    return dot / math.sqrt(na * nb);
  }

  /// 按相似度降序取前 [k] 个达到 [threshold] 的元素；同分保持输入顺序。
  static List<(T, double)> topK<T>(
    Float32List query,
    Iterable<T> items,
    Float32List Function(T item) vectorOf, {
    required int k,
    double threshold = 0,
  }) {
    if (k <= 0) return const [];
    final scored = <(int, T, double)>[];
    var index = 0;
    for (final item in items) {
      final vector = vectorOf(item);
      if (vector.length == query.length) {
        final score = cosine(query, vector);
        if (score >= threshold) scored.add((index, item, score));
      }
      index++;
    }
    scored.sort((l, r) {
      final byScore = r.$3.compareTo(l.$3);
      return byScore != 0 ? byScore : l.$1.compareTo(r.$1);
    });
    return [for (final e in scored.take(k)) (e.$2, e.$3)];
  }
}
