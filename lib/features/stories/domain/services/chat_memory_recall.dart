// 只读当前会话的向量检索结果并在后台安排增量索引，任何失败都按无召回处理。
import 'dart:async';

import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_chunk.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';

import '../models/chat_message.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_session.dart';
import 'reply_variable_projection.dart';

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
  final stream = session.messageStream;
  final characterId = session.promptCharacter.id;
  bool isCurrent() =>
      identical(session.messageStream, stream) &&
      session.promptCharacter.id == characterId;
  try {
    final settings = await repository.loadSettings();
    if (!isCurrent() || !settings.isValid || !settings.vector.enabled) {
      return null;
    }
    final sessionMemory = repository is SessionMemoryRepository
        ? await repository.loadSessionMemory(session.id)
        : null;
    if (!isCurrent()) return null;
    final effective =
        (sessionMemory?.injectionSettings ?? settings.injectionSettings)
            .toMemorySettings();
    final query = _queryText(session, currentInput, stream: stream);
    if (query == null) return null;
    var complete = true;
    final entries = await _enabledEntries(
      repository,
      session.id,
      characterId: characterId,
      onReadError: () => complete = false,
    );
    if (!isCurrent()) return null;
    final messageSources = _messageSources(session, stream: stream);
    // 本轮只读旧索引；检索结束后后台核对历史，避免重建与查询互相竞争。
    final hits = await indexer
        .recall(
          sessionId: session.id,
          query: query,
          settings: settings.vector,
          contextTexts: const [],
          currentMessageSources: messageSources,
          summarySources: entries,
          deferLimitToInjection: true,
        )
        .timeout(timeout)
        .whenComplete(() {
          if (!complete || !isCurrent()) return;
          indexer.scheduleIndex(
            session.id,
            messageSources,
            summarySources: entries,
            isCurrent: isCurrent,
          );
        });
    if (!isCurrent() || hits.isEmpty) return null;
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

Future<void> scheduleChatMemoryIndex({
  required MemoryRepository? repository,
  required MemoryVectorIndexer? indexer,
  required ChatSession session,
  required bool Function() isCurrent,
}) async {
  if (repository == null || !isCurrent()) return;
  final settings = await repository.loadSettings();
  if (!isCurrent() || !settings.vector.enabled) return;
  if (!settings.isValid ||
      !isValidMemorySessionId(session.id) ||
      indexer == null) {
    throw StateError('记忆向量索引不可用');
  }
  final summaries = await _enabledEntries(
    repository,
    session.id,
    characterId: session.promptCharacter.id,
  );
  if (!isCurrent()) return;
  await indexer.index(
    session.id,
    _messageSources(session),
    summarySources: summaries,
    isCurrent: isCurrent,
  );
}

List<MemorySource> _messageSources(
  ChatSession session, {
  ChatMessageStream? stream,
}) => [
  for (final (index, message)
      in (stream ?? session.messageStream).messages.indexed)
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
];

Future<List<MemorySummarySource>> _enabledEntries(
  MemoryRepository repository,
  String sessionId, {
  String? characterId,
  void Function()? onReadError,
}) async {
  final seenIds = <String>{};
  final sources = <MemorySummarySource>[];
  void collect(
    Iterable<MemoryEntry> items,
    String Function(String entryId) buildSourceId,
  ) {
    for (final entry in items) {
      if (!entry.isValid || !entry.enabled || entry.content.trim().isEmpty) {
        continue;
      }
      final sourceId = buildSourceId(entry.id);
      if (seenIds.add(sourceId)) {
        sources.add((id: sourceId, text: entry.content));
      }
    }
  }

  try {
    collect(
      await repository.loadEntries(sessionId),
      MemoryVectorIndexer.sessionSummarySourceId,
    );
  } catch (_) {
    if (onReadError == null) rethrow;
    onReadError();
  }
  if (characterId != null &&
      isValidMemoryCharacterId(characterId) &&
      repository is CharacterMemoryRepository) {
    try {
      collect(
        await repository.loadCharacterEntries(characterId),
        (entryId) =>
            MemoryVectorIndexer.characterSummarySourceId(characterId, entryId),
      );
    } catch (_) {
      if (onReadError == null) rethrow;
      onReadError();
    }
  }
  return sources;
}

String? _queryText(
  ChatSession session,
  String currentInput, {
  ChatMessageStream? stream,
}) {
  final recent = <String>[];
  for (final message in (stream ?? session.messageStream).messages) {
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
  if (text.length <= 2000) return text;
  var start = text.length - 2000;
  final first = text.codeUnitAt(start);
  if (first >= 0xDC00 && first <= 0xDFFF) {
    start++;
  }
  return text.substring(start);
}
