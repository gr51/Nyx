// 在后台增量索引会话消息、摘要并执行记忆向量检索；embedding 不可用时静默跳过。
import 'dart:async';

import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import '../models/memory_vector_chunk.dart';
import '../models/memory_vector_settings.dart';
import '../repositories/memory_embedder.dart';
import '../repositories/memory_vector_repository.dart';
import 'memory_chunker.dart';
import 'memory_vector_math.dart';

/// 带稳定来源标识的摘要条目，避免列表增删或角色切换导致下标漂移和重复向量化。
typedef MemorySummarySource = ({String id, String text});

final class MemoryVectorIndexer {
  MemoryVectorIndexer({
    required this.vectors,
    required this.resolveEmbedder,
    this.chunker = const MemoryChunker(),
  });

  static String sessionSummarySourceId(String entryId) => 'session:$entryId';

  static String characterSummaryPrefix(String characterId) =>
      'char:$characterId:';

  static String characterSummarySourceId(String characterId, String entryId) =>
      'char:$characterId:$entryId';

  final MemoryVectorRepository vectors;

  /// 每次索引与检索重新解析，模型设置变化立即生效；未配置时返回 null。
  final Future<MemoryEmbedder?> Function() resolveEmbedder;
  final MemoryChunker chunker;
  final _sessions = <String, Future<void>>{};
  final _deleting = <String>{};
  bool _closed = false;

  /// 在当前发送完成后 unawaited 调用；同一会话内串行，避免索引交错。
  void scheduleIndex(
    ChatSession session, {
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
  }) {
    if (_closed || _deleting.contains(session.id)) return;
    final previous = _sessions[session.id] ?? Future<void>.value();
    final snapshot = ChatSession.fromSnapshot(session.snapshot());
    final summarySnapshot = List<String>.of(summaries);
    final summarySourceSnapshot = List<MemorySummarySource>.of(summarySources);
    final run = previous.then<void>((_) async {
      if (_closed || _deleting.contains(session.id)) return;
      try {
        await index(
          snapshot,
          summaries: summarySnapshot,
          summarySources: summarySourceSnapshot,
        );
      } catch (_) {
        // 建索引失败不能影响聊天；下一次发送会重试变化的片段。
      }
    });
    late final Future<void> tracked;
    tracked = run.whenComplete(() {
      if (identical(_sessions[session.id], tracked)) {
        _sessions.remove(session.id);
      }
    });
    _sessions[session.id] = tracked;
  }

  Future<void> index(
    ChatSession session, {
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
  }) async {
    if (_closed || _deleting.contains(session.id)) return;
    final encoder = await resolveEmbedder();
    if (_closed || encoder == null) return;
    final sources = _sources(
      session,
      summaries,
      summarySources: summarySources,
    );
    final chunks = chunker.chunk(sources);
    final state = await vectors.loadState(session.id);
    final sameModel =
        state?.model == encoder.model && state?.needsRebuild == false;
    final current = sameModel && state != null
        ? state
        : await vectors.reset(session.id, model: encoder.model);
    final hashes = await vectors.loadHashes(session.id);
    final changed = [
      for (final chunk in chunks)
        if (hashes[chunk.id] != chunk.hash) chunk,
    ];
    if (changed.isNotEmpty) {
      final raw = await encoder.embed([
        for (final chunk in changed) chunk.text,
      ]);
      if (_closed) return;
      if (raw.length != changed.length) {
        await vectors.markStale(session.id);
        return;
      }
      final records = <MemoryVectorRecord>[];
      for (var i = 0; i < changed.length; i++) {
        final vector = MemoryVectorMath.normalize(raw[i]);
        if (vector == null ||
            (current.dims > 0 && vector.length != current.dims) ||
            (records.isNotEmpty && vector.length != records.first.dims)) {
          await vectors.markStale(session.id);
          return;
        }
        records.add(
          MemoryVectorRecord(
            chunk: changed[i],
            model: encoder.model,
            vector: vector,
          ),
        );
      }
      await vectors.upsert(session.id, records);
    }
    final active = {for (final chunk in chunks) chunk.id};
    await vectors.finish(
      session.id,
      removed: hashes.keys.where((id) => !active.contains(id)).toSet(),
      epoch: current.epoch,
    );
  }

  /// 先封锁新索引，再等待该会话已接收的索引任务，最后删除派生向量。
  Future<void> deleteSession(String sessionId) async {
    if (_closed) return;
    _deleting.add(sessionId);
    try {
      await _sessions[sessionId];
      await vectors.deleteSession(sessionId);
      _sessions.remove(sessionId);
    } finally {
      _deleting.remove(sessionId);
    }
  }

  /// 先等待当前已排队的索引任务，再物理清除该角色在全部会话中的跨会话记忆分块。
  Future<void> purgeCharacterMemories(String characterId) async {
    if (_closed || characterId.isEmpty) return;
    if (vectors case final MemoryVectorSourcePurge purge) {
      await Future.wait(_sessions.values.toList());
      if (_closed) return;
      await purge.deleteBySourcePrefix(characterSummaryPrefix(characterId));
    }
  }

  /// 先等待当前已排队的索引任务，再物理清除指定角色记忆条目的派生向量分块。
  Future<void> purgeCharacterMemoryEntries(
    String characterId,
    Iterable<String> entryIds,
  ) async {
    if (_closed || characterId.isEmpty) return;
    if (vectors case final MemoryVectorSourcePurge purge) {
      final ids = entryIds.where((id) => id.isNotEmpty).toSet();
      if (ids.isEmpty) return;
      await Future.wait(_sessions.values.toList());
      if (_closed) return;
      for (final entryId in ids) {
        await purge.deleteBySourceId(
          characterSummarySourceId(characterId, entryId),
        );
      }
    }
  }

  Future<List<MemoryRecallHit>> recall({
    required String sessionId,
    required String query,
    required MemoryVectorSettings settings,
    required List<String> contextTexts,
    ChatSession? currentSession,
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
    bool deferLimitToInjection = false,
  }) async {
    if (_closed ||
        _deleting.contains(sessionId) ||
        !settings.isValid ||
        !settings.enabled ||
        (currentSession != null && currentSession.id != sessionId)) {
      return const [];
    }
    final encoder = await resolveEmbedder();
    if (_closed || encoder == null) {
      return const [];
    }
    final state = await vectors.loadState(sessionId);
    if (state == null ||
        state.needsRebuild ||
        state.model != encoder.model ||
        state.dims <= 0) {
      return const [];
    }
    final raw = await encoder.embed([query]);
    if (raw.length != 1) return const [];
    final queryVector = MemoryVectorMath.normalize(raw.single);
    if (_closed || queryVector == null) return const [];
    if (queryVector.length != state.dims) {
      await vectors.markStale(sessionId);
      return const [];
    }
    final records = await vectors.loadVectors(
      sessionId,
      model: encoder.model,
      dims: state.dims,
    );
    // 删除、隐藏、编辑或切换候选后，旧派生记录不能在异步重建前泄漏回请求。
    final active = currentSession == null
        ? null
        : {
            for (final chunk in chunker.chunk(
              _sources(
                currentSession,
                summaries,
                summarySources: summarySources,
              ),
            ))
              chunk.id: chunk.hash,
          };
    final eligible = records.where(
      (record) =>
          (active == null || active[record.chunk.id] == record.chunk.hash) &&
          !contextTexts.any((text) => text.contains(record.chunk.text)),
    );
    final ranked = MemoryVectorMath.topK(
      queryVector,
      eligible,
      (record) => record.vector,
      // 实际保留的历史要等预算装配后才能确定，此时再按 top-K 去重和限流。
      k: deferLimitToInjection ? records.length : settings.topK,
      threshold: settings.threshold,
    );
    return [
      for (final (record, score) in ranked)
        MemoryRecallHit(chunk: record.chunk, score: score),
    ];
  }

  /// 关闭前等待已接收的索引任务，避免 SQLite 连接先于写入释放。
  Future<void> close() async {
    final pending = _sessions.values.toList();
    dispose();
    await Future.wait(pending);
  }

  void dispose() {
    _closed = true;
    _sessions.clear();
  }

  static List<MemorySource> _sources(
    ChatSession session,
    List<String> summaries, {
    List<MemorySummarySource> summarySources = const [],
  }) => [
    for (final (index, message) in session.messageStream.messages.indexed)
      if (!message.hidden && message.mes.trim().isNotEmpty)
        MemorySource(
          id: message.id,
          kind: MemorySourceKind.message,
          text: ReplyVariableProjection.stripDirectives(
            message.mes,
            sessionId: session.id,
          ),
          order: index,
          speaker: message.role == ChatMessageRole.user ? '用户' : '角色',
        ),
    for (final entry in summarySources)
      if (entry.id.isNotEmpty && entry.text.trim().isNotEmpty)
        MemorySource(
          id: entry.id,
          kind: MemorySourceKind.summary,
          text: entry.text,
          speaker: '摘要',
        ),
    for (final (index, summary) in summaries.indexed)
      if (summary.trim().isNotEmpty)
        MemorySource(
          id: 'summary-$index',
          kind: MemorySourceKind.summary,
          text: summary,
          speaker: '摘要',
        ),
  ];
}
