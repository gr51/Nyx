// 声明记忆向量检索使用的 embedding 调用边界与按用途解析模型的入口。
abstract interface class MemoryEmbedder {
  /// 稳定的模型标识（供应商 ID/模型 ID），写入索引用于判断是否需要重建。
  String get model;

  /// 按输入顺序返回每段文本的向量；任一段失败时整体抛出。
  Future<List<List<double>>> embed(List<String> texts);
}

abstract interface class MemoryEmbedderResolver {
  /// 模型设置未指定记忆向量用途，或指定的连接不支持 embedding 时返回 null。
  Future<MemoryEmbedder?> resolve();
}

final class MemoryEmbeddingException implements Exception {
  const MemoryEmbeddingException(this.reason);

  final String reason;

  @override
  String toString() => 'MemoryEmbeddingException($reason)';
}
