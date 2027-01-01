// 声明按会话保存片段向量、索引模型、维度与重建标记的持久化边界。
import '../models/memory_vector_chunk.dart';

/// 会话索引头：记录建索引所用模型、维度、是否等待重建与重建代次。
final class MemoryVectorIndexState {
  const MemoryVectorIndexState({
    required this.model,
    required this.dims,
    required this.needsRebuild,
    required this.epoch,
  });

  final String model;

  /// 首个向量写入前为 0。
  final int dims;
  final bool needsRebuild;

  /// 每次标记重建都会递增；只有代次未变时 [MemoryVectorRepository.finish] 才清除标记。
  final int epoch;
}

final class MemoryVectorDimensionMismatch implements Exception {
  const MemoryVectorDimensionMismatch();
}

abstract interface class MemoryVectorRepository {
  Future<MemoryVectorIndexState?> loadState(String sessionId);

  /// 片段 ID 到内容哈希，用于增量比较。
  Future<Map<String, String>> loadHashes(String sessionId);

  /// 只返回模型与维度都匹配的向量。
  Future<List<MemoryVectorRecord>> loadVectors(
    String sessionId, {
    required String model,
    required int dims,
  });

  /// 清空会话片段并以 [model] 开始重建；重建标记保持为真直到 [finish]。
  Future<MemoryVectorIndexState> reset(
    String sessionId, {
    required String model,
  });

  /// 写入或替换片段；首次写入确定会话维度，维度不一致时抛出
  /// [MemoryVectorDimensionMismatch]。
  Future<void> upsert(String sessionId, List<MemoryVectorRecord> records);

  /// 删除不再存在于会话中的片段；代次未变时清除重建标记。
  Future<void> finish(
    String sessionId, {
    required Set<String> removed,
    required int epoch,
  });

  Future<void> markStale(String sessionId);

  /// 删除会话的索引头和全部派生向量。
  Future<void> deleteSession(String sessionId);

  /// 将全部会话标记为需要重建。
  Future<void> markAllStale();

  Future<void> close();
}

/// 可选的按来源 ID 清理接口，用于在物理遗忘或删卡后同步清除派生向量分块。
abstract interface class MemoryVectorSourcePurge {
  /// 物理删除所有会话中 `source_id` 以 [sourceIdPrefix] 开头的派生分块。
  Future<void> deleteBySourcePrefix(String sourceIdPrefix);

  /// 物理删除所有会话中 `source_id` 等于 [sourceId] 的派生分块。
  Future<void> deleteBySourceId(String sourceId);
}
