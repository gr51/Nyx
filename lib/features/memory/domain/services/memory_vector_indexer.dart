import 'dart:async';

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

  void scheduleIndex(
    String sessionId,
    List<MemorySource> messageSources, {
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
    bool Function()? isCurrent,
  }) {
    if (_closed || _deleting.contains(sessionId)) return;
    index(
      sessionId,
      messageSources,
      summaries: summaries,
      summarySources: summarySources,
      isCurrent: isCurrent,
    ).ignore();
  }

  Future<void> index(
    String sessionId,
    List<MemorySource> messageSources, {
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
    bool Function()? isCurrent,
  }) {
    if (_closed || _deleting.contains(sessionId)) {
      return Future<void>.error(StateError('会话索引已关闭'));
    }
    final previous = _sessions[sessionId] ?? Future<void>.value();
    final sources = _sources(
      messageSources,
      summaries,
      summarySources: summarySources,
    );
    bool current() {
      if (isCurrent != null && !isCurrent()) return false;
      if (_closed || _deleting.contains(sessionId)) {
        throw StateError('会话索引已关闭');
      }
      return true;
    }

    final run = previous.then<void>((_) => _index(sessionId, sources, current));
    late final Future<void> tracked;
    tracked = run.catchError((Object _) {}).whenComplete(() {
      if (identical(_sessions[sessionId], tracked)) {
        _sessions.remove(sessionId);
      }
    });
    _sessions[sessionId] = tracked;
    return run;
  }

  Future<void> _index(
    String sessionId,
    List<MemorySource> sources,
    bool Function() current,
  ) async {
    if (!current()) return;
    final encoder = await resolveEmbedder();
    if (!current()) return;
    if (encoder == null || encoder.model.trim().isEmpty) {
      throw StateError('未配置记忆向量模型');
    }
    final chunks = chunker.chunk(sources);
    final state = await vectors.loadState(sessionId);
    if (!current()) return;
    final reusable =
        state != null &&
            state.model == encoder.model &&
            !state.needsRebuild &&
            state.dims > 0
        ? state
        : null;
    final hashes = reusable != null
        ? await vectors.loadHashes(sessionId)
        : const <String, String>{};
    if (!current()) return;
    final changed = [
      for (final chunk in chunks)
        if (hashes[chunk.id] != chunk.hash) chunk,
    ];
    final records = <MemoryVectorRecord>[];
    if (changed.isNotEmpty) {
      final raw = await encoder.embed([
        for (final chunk in changed) chunk.text,
      ]);
      if (!current()) return;
      if (raw.length != changed.length) {
        throw StateError('返回的记忆向量数量不匹配');
      }
      for (var offset = 0; offset < changed.length; offset++) {
        final vector = MemoryVectorMath.normalize(raw[offset]);
        if (vector == null ||
            (reusable != null && vector.length != reusable.dims) ||
            (records.isNotEmpty && vector.length != records.first.dims)) {
          if (reusable != null) await vectors.markStale(sessionId);
          throw const MemoryVectorDimensionMismatch();
        }
        records.add(
          MemoryVectorRecord(
            chunk: changed[offset],
            model: encoder.model,
            vector: vector,
          ),
        );
      }
    }
    final latest = await vectors.loadState(sessionId);
    if (!current()) return;
    if (latest?.epoch != state?.epoch) throw StateError('记忆索引已变更');
    final header =
        reusable ?? await vectors.reset(sessionId, model: encoder.model);
    if (!current()) return;
    if (records.isNotEmpty) {
      await vectors.upsert(sessionId, records);
      if (!current()) {
        await vectors.markStale(sessionId);
        return;
      }
    }
    final active = {for (final chunk in chunks) chunk.id};
    await vectors.finish(
      sessionId,
      removed: hashes.keys.where((id) => !active.contains(id)).toSet(),
      epoch: header.epoch,
    );
    final saved = await vectors.loadState(sessionId);
    if (!current()) {
      await vectors.markStale(sessionId);
      return;
    }
    if (saved == null ||
        saved.epoch != header.epoch ||
        saved.needsRebuild ||
        saved.model != encoder.model ||
        (chunks.isNotEmpty && saved.dims <= 0)) {
      throw StateError('记忆索引未成功写入');
    }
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
    List<MemorySource>? currentMessageSources,
    List<String> summaries = const [],
    List<MemorySummarySource> summarySources = const [],
    bool deferLimitToInjection = false,
  }) async {
    if (_closed ||
        _deleting.contains(sessionId) ||
        !settings.isValid ||
        !settings.enabled) {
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
    final active = currentMessageSources == null
        ? null
        : {
            for (final chunk in chunker.chunk(
              _sources(
                currentMessageSources,
                summaries,
                summarySources: summarySources,
              ),
            ))
              chunk.id: chunk.hash,
          };
    final normalizedContext = [
      for (final text in contextTexts) MemoryChunker.normalizeText(text),
    ];
    final eligible = records.where(
      (record) =>
          (active == null || active[record.chunk.id] == record.chunk.hash) &&
          !normalizedContext.any((text) => text.contains(record.chunk.text)),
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
    List<MemorySource> messageSources,
    List<String> summaries, {
    List<MemorySummarySource> summarySources = const [],
  }) => [
    ...messageSources,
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
