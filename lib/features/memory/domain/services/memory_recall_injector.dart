// 从检索命中中排除已在上下文窗口的片段，按 token 预算拼成单个深度提示词备注。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart'
    show DepthNote;

import '../models/memory_vector_chunk.dart';
import '../models/memory_vector_settings.dart';

/// 预取好的检索结果；装配请求时按实际保留的历史正文生成备注。
final class MemoryRecallCandidates {
  const MemoryRecallCandidates({
    required this.hits,
    required this.settings,
    required this.depth,
    required this.role,
  });

  final List<MemoryRecallHit> hits;
  final MemoryVectorSettings settings;
  final int depth;
  final PromptRole role;

  DepthNote? build(
    List<String> contextTexts, {
    TextTokenCounter counter = const EstimatedTextTokenCounter(),
  }) => const MemoryRecallInjector().build(
    hits: hits,
    contextTexts: contextTexts,
    topK: settings.topK,
    maxTokens: settings.maxTokens,
    depth: depth,
    role: role,
    counter: counter,
  );
}

final class MemoryRecallInjector {
  const MemoryRecallInjector();

  static const header = '以下是与当前对话相关的早期记录，仅作背景参考：';
  static const noteOrder = 91;

  /// [contextTexts] 是本轮实际保留在请求里的历史正文。
  DepthNote? build({
    required List<MemoryRecallHit> hits,
    required List<String> contextTexts,
    required int topK,
    required int maxTokens,
    required int depth,
    required PromptRole role,
    TextTokenCounter counter = const EstimatedTextTokenCounter(),
  }) {
    if (hits.isEmpty || topK <= 0 || maxTokens <= 0) return null;
    final context = [
      for (final text in contextTexts)
        if (text.trim().isNotEmpty) _squash(text),
    ];
    bool inContext(MemoryChunk chunk) {
      if (chunk.source.kind != MemorySourceKind.message) return false;
      final needle = _squash(chunk.text);
      return context.any((text) => text.contains(needle));
    }

    var used = counter.count(header).value;
    if (used > maxTokens) return null;
    final picked = <MemoryRecallHit>[];
    final seen = <String>{};
    for (final hit in hits) {
      if (picked.length >= topK) break;
      if (!seen.add(hit.chunk.id) || inContext(hit.chunk)) continue;
      final cost = counter.count(_line(hit.chunk)).value + 1;
      // 放不下的长片段让位给后面更短的命中，不截断正文。
      if (used + cost > maxTokens) continue;
      picked.add(hit);
      used += cost;
    }
    if (picked.isEmpty) return null;
    // 摘要在前，消息按会话先后排列，便于模型理解时间顺序。
    picked.sort((l, r) {
      final a = l.chunk.source;
      final b = r.chunk.source;
      if (a.kind != b.kind) return a.kind == MemorySourceKind.summary ? -1 : 1;
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : l.chunk.id.compareTo(r.chunk.id);
    });
    return (
      depth: depth,
      order: noteOrder,
      role: role,
      text: [header, for (final hit in picked) _line(hit.chunk)].join('\n'),
    );
  }

  static String _line(MemoryChunk chunk) {
    final speaker = chunk.source.kind == MemorySourceKind.summary
        ? '摘要'
        : chunk.source.speaker;
    return speaker.isEmpty ? '- ${chunk.text}' : '- [$speaker] ${chunk.text}';
  }

  static String _squash(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();
}
