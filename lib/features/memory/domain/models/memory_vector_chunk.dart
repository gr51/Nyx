// 描述可索引的会话来源、分块结果、带模型与维度的向量记录及检索命中。
import 'dart:typed_data';

enum MemorySourceKind { message, summary }

/// 一条可检索的原文：会话消息或长期记忆摘要。
final class MemorySource {
  const MemorySource({
    required this.id,
    required this.kind,
    required this.text,
    this.order = -1,
    this.speaker = '',
  });

  final String id;
  final MemorySourceKind kind;
  final String text;

  /// 消息在会话中的先后序号；摘要为 -1，不参与「已在上下文」排除。
  final int order;

  /// 注入时的说话人标签，例如「用户」「角色」。
  final String speaker;
}

/// 来源切出的一个片段；[hash] 随正文、来源和说话人变化。
final class MemoryChunk {
  const MemoryChunk({
    required this.id,
    required this.source,
    required this.text,
    required this.hash,
  });

  final String id;
  final MemorySource source;
  final String text;
  final String hash;
}

/// 已持久化的片段向量；[model] 与 [dims] 决定能否与查询向量比较。
final class MemoryVectorRecord {
  const MemoryVectorRecord({
    required this.chunk,
    required this.model,
    required this.vector,
  });

  final MemoryChunk chunk;
  final String model;
  final Float32List vector;

  int get dims => vector.length;
}

final class MemoryRecallHit {
  const MemoryRecallHit({required this.chunk, required this.score});

  final MemoryChunk chunk;
  final double score;
}
