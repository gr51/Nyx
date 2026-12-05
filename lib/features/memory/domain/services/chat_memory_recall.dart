// 只读当前会话的向量检索结果并在后台安排增量索引，任何失败都按无召回处理。
import 'dart:async';

import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import '../repositories/memory_repository.dart';
import 'memory_recall_injector.dart';
import 'memory_vector_indexer.dart';

/// 用最近几条消息和本轮输入作为查询；返回的候选在装配请求时再排除已保留历史。
Future<MemoryRecallCandidates?> loadChatMemoryRecall({
  required MemoryRepository? repository,
  required MemoryVectorIndexer? indexer,
  required ChatSession session,
  required String currentInput,
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (repository == null || indexer == null) return null;
  if (!isValidMemorySessionId(session.id)) return null;
  try {
    final settings = await repository.loadSettings();
    if (!settings.isValid || !settings.vector.enabled) return null;
    final sessionMemory = repository is SessionMemoryRepository
        ? await repository.loadSessionMemory(session.id)
        : null;
    final effective =
        (sessionMemory?.injectionSettings ?? settings.injectionSettings)
            .toMemorySettings();
    final query = _queryText(session, currentInput);
    if (query == null) return null;
    final entries = await _enabledEntries(repository, session.id);
    // 本轮只读旧索引；检索结束后后台核对历史，避免重建与查询互相竞争。
    final hits = await indexer
        .recall(
          sessionId: session.id,
          query: query,
          settings: settings.vector,
          contextTexts: const [],
          currentSession: session,
          summaries: entries,
          deferLimitToInjection: true,
        )
        .timeout(timeout)
        .whenComplete(() => indexer.scheduleIndex(session, summaries: entries));
    if (hits.isEmpty) return null;
    return MemoryRecallCandidates(
      hits: hits,
      settings: settings.vector,
      depth: effective.injectionDepth,
      role: effective.injectionRole,
    );
  } catch (_) {
    // 未配置 embedding、网络失败或本地库不可用时，聊天照常进行。
    return null;
  }
}

/// 成功回复后纳入刚完成的消息；只接收快照，任何索引故障都不影响聊天。
Future<void> scheduleChatMemoryIndex({
  required MemoryRepository? repository,
  required MemoryVectorIndexer? indexer,
  required ChatSession session,
}) async {
  if (repository == null ||
      indexer == null ||
      !isValidMemorySessionId(session.id)) {
    return;
  }
  final snapshot = ChatSession.fromSnapshot(session.snapshot());
  try {
    final settings = await repository.loadSettings();
    if (!settings.isValid || !settings.vector.enabled) return;
    final summaries = await _enabledEntries(repository, snapshot.id);
    indexer.scheduleIndex(snapshot, summaries: summaries);
  } catch (_) {
    // 辅助索引失败时下一次发送再重试。
  }
}

Future<List<String>> _enabledEntries(
  MemoryRepository repository,
  String sessionId,
) async {
  try {
    final entries = await repository.loadEntries(sessionId);
    return [
      for (final entry in entries)
        if (entry.isValid && entry.enabled && entry.content.trim().isNotEmpty)
          entry.content,
    ];
  } catch (_) {
    // 摘要读不到时只索引消息。
    return const [];
  }
}

String? _queryText(ChatSession session, String currentInput) {
  final recent = <String>[];
  for (final message in session.messageStream.messages) {
    if (message.hidden || message.mes.trim().isEmpty) continue;
    recent.add(
      ReplyVariableProjection.stripDirectives(
        message.mes,
        sessionId: session.id,
      ),
    );
    if (recent.length > 4) recent.removeAt(0);
  }
  final input = ReplyVariableProjection.stripDirectives(
    currentInput,
    sessionId: session.id,
  ).trim();
  final parts = [...recent, if (input.isNotEmpty) input];
  final text = parts.join('\n').trim();
  if (text.isEmpty) return null;
  return text.length > 2000 ? text.substring(text.length - 2000) : text;
}
