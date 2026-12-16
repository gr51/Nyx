// 从当前会话的可见消息中提取供插件沙箱使用的文档和消息身份。
import 'dart:collection';
import 'dart:convert';

import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:nyx/core/platform/script_sandbox/frontend_document_detector.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_failure.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_projection.dart';
import 'package:nyx/features/library/domain/services/character_expression_marker.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_reasoning_splitter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';

typedef ChatSandboxDocumentProjection = ({
  String? messageKey,
  String? messageId,
  bool conversationSurfaceTriggered,
  SandboxProjection projection,
  List<({int start, int end, int frameIndex, String document})> segments,
});

final _projectionCache =
    <String, LinkedHashMap<String, _CachedCardProjection>>{};
final _normalizedTextCache = LinkedHashMap<String, String>.identity();

final class _CachedCardProjection {
  const _CachedCardProjection({
    required this.messageId,
    required this.sourceText,
    required this.displayedText,
    required this.selection,
    required this.messageIndex,
    required this.projection,
  });

  final String messageId;
  final String sourceText;
  final String displayedText;
  final int selection;
  final int messageIndex;
  final ChatSandboxDocumentProjection? projection;
}

/// 默认的会话表面触发模式，只决定是否启用会话文档表面，不解释作者自定义标签或指令。
final defaultConversationSurfaceTriggerPattern = RegExp(
  r'<StatusPlaceHolderImpl/>|<UpdateVariable>|</UpdateVariable>',
  caseSensitive: false,
);

/// 判断消息文本是否命中会话文档表面触发条件。
bool chatMessageHasConversationSurfaceTriggers(
  String text, {
  RegExp? triggerPattern,
  Iterable<String>? triggerMarkers,
}) {
  if (triggerMarkers != null) {
    final lower = text.toLowerCase();
    for (final marker in triggerMarkers) {
      if (marker.isNotEmpty && lower.contains(marker.toLowerCase())) {
        return true;
      }
    }
    return false;
  }
  return (triggerPattern ?? defaultConversationSurfaceTriggerPattern).hasMatch(
    text,
  );
}

typedef RenderableFrontendCardScan = ({
  bool hasDocument,
  List<({int start, int end})> interactiveSegments,
});

/// 与沙箱文档投影保持一致的轻量识别，供历史楼层按需加载状态栏按钮使用。
RenderableFrontendCardScan scanRenderableFrontendCard(String displayedText) {
  if (!displayedText.contains('<')) {
    return (hasDocument: false, interactiveSegments: const []);
  }
  try {
    final documents = detectFrontendDocuments(
      displayedText,
      extractFromMessage: true,
    );
    if (documents.isNotEmpty) {
      return (hasDocument: true, interactiveSegments: const []);
    }
    final segments = <({int start, int end})>[];
    var cursor = 0;
    while (segments.length < 8) {
      final segment = detectInteractiveFrontendSegment(
        displayedText.substring(cursor),
      );
      if (segment == null) break;
      segments.add((start: cursor + segment.start, end: cursor + segment.end));
      cursor += segment.end;
    }
    return (
      hasDocument: false,
      interactiveSegments: segments.isEmpty
          ? const []
          : List.unmodifiable(segments),
    );
  } on SandboxException {
    return (hasDocument: false, interactiveSegments: const []);
  }
}

/// 选择最新可见且未在生成的卡片文档，否则尝试开场白；指定 [targetMessageKey]
/// 时优先投影对应可见楼层（不可用或无文档时回退到默认最新楼层）。
/// 当 [includeBackgroundDock] 为真且最新可见消息本身不含内嵌 HTML 文档时，
/// 仍将后台脚本停靠区挂到该最新消息楼层。
ChatSandboxDocumentProjection projectChatSandboxDocuments(
  ChatSession session, {
  ChatDisplayText? display,
  bool includeBackgroundDock = false,
  RegExp? triggerPattern,
  Iterable<String>? triggerMarkers,
  ChatMessageStream? streamOverride,
  String? targetMessageKey,
}) {
  final stopwatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
  final stream = streamOverride ?? session.messageStream;
  final entries = streamOverride == null
      ? session.entries
      : stream.projectEntries();
  final turns = streamOverride == null ? session.turns : stream.projectTurns();
  final turnsById = {for (final turn in turns) turn.id: turn};
  final sessionCache = _projectionCache.putIfAbsent(
    session.id,
    () => LinkedHashMap<String, _CachedCardProjection>(),
  );
  while (_projectionCache.length > 4) {
    _projectionCache.remove(_projectionCache.keys.first);
  }

  if (targetMessageKey != null) {
    final targetProjection = _projectTargetMessage(
      session,
      stream,
      entries,
      turnsById,
      sessionCache,
      targetMessageKey: targetMessageKey,
      display: display,
      triggerPattern: triggerPattern,
      triggerMarkers: triggerMarkers,
    );
    if (targetProjection != null) {
      return _finishProjection(targetProjection, stopwatch, session);
    }
  }

  String? triggerText;
  String? latestDockKey;
  String? latestDockMessageId;

  for (final entry in entries.reversed) {
    final record = entry.record;
    if (record.role != ChatMessageRole.assistant || record.hidden) continue;
    final link = entry.turn;
    final turn = link == null ? null : turnsById[link.state.id];
    final visibleTurn =
        link == null ||
        (turn != null &&
            turn.assistantVisibility == ChatMessageVisibility.visible);
    if (triggerText == null &&
        visibleTurn &&
        (turn == null || turn.status != ChatTurnStatus.failed)) {
      triggerText = turn?.assistantText ?? record.mes;
    }
    if (!visibleTurn ||
        (turn != null &&
            (turn.status == ChatTurnStatus.generating ||
                turn.status == ChatTurnStatus.failed))) {
      continue;
    }

    final key = link == null
        ? ChatDisplayText.rowKey(session.id, record.id)
        : ChatDisplayText.replyKey(session.id, link.state.id);
    final index = stream.indexOfId(record.id);
    final selection =
        turn?.selectedReply ??
        stream.messageAt(index)?.swipeId ??
        record.swipeId;
    latestDockKey ??= key;
    latestDockMessageId ??= record.id;

    final sourceText = turn?.assistantText ?? record.mes;
    final projection = _projectOrCacheEntry(
      session,
      sessionCache,
      key: key,
      messageId: record.id,
      sourceText: sourceText,
      messageIndex: index,
      selection: selection,
      display: display,
    );
    if (projection != null) {
      return _finishProjection(
        _withConversationTrigger(
          projection,
          _hasConversationTrigger(triggerText, triggerPattern, triggerMarkers),
        ),
        stopwatch,
        session,
      );
    }
    if (includeBackgroundDock) {
      return _finishProjection(
        _emptyAt(
          key,
          record.id,
          _hasConversationTrigger(triggerText, triggerPattern, triggerMarkers),
        ),
        stopwatch,
        session,
      );
    }
  }

  if (triggerText == null &&
      stream.openingVisibility == ChatMessageVisibility.visible) {
    triggerText = _openingTextOf(session, stream);
  }
  final conversationSurfaceTriggered = _hasConversationTrigger(
    triggerText,
    triggerPattern,
    triggerMarkers,
  );
  return _projectOpeningOrDock(
    session,
    stream,
    sessionCache,
    display: display,
    stopwatch: stopwatch,
    conversationSurfaceTriggered: conversationSurfaceTriggered,
    latestDockKey: latestDockKey,
    latestDockMessageId: latestDockMessageId,
    includeBackgroundDock: includeBackgroundDock,
  );
}

ChatSandboxDocumentProjection? _projectTargetMessage(
  ChatSession session,
  ChatMessageStream stream,
  List<ChatMessageStreamEntry> entries,
  Map<String, ChatTurn> turnsById,
  LinkedHashMap<String, _CachedCardProjection> sessionCache, {
  required String targetMessageKey,
  required ChatDisplayText? display,
  required RegExp? triggerPattern,
  required Iterable<String>? triggerMarkers,
}) {
  final conversationSurfaceTriggered = _hasConversationTrigger(
    _latestConversationSurfaceText(session, stream, entries, turnsById),
    triggerPattern,
    triggerMarkers,
  );
  final openingKey = ChatDisplayText.openingKey(session.id);
  if (targetMessageKey == openingKey) {
    final messageId = stream.openingMessageId;
    if (stream.openingVisibility != ChatMessageVisibility.visible ||
        messageId == null) {
      return null;
    }
    final projection = _projectOrCacheEntry(
      session,
      sessionCache,
      key: openingKey,
      messageId: messageId,
      sourceText: _openingTextOf(session, stream),
      messageIndex: stream.indexOfId(messageId),
      selection: 0,
      display: display,
    );
    return projection == null
        ? null
        : _withConversationTrigger(projection, conversationSurfaceTriggered);
  }
  for (final entry in entries) {
    final record = entry.record;
    if (record.role != ChatMessageRole.assistant || record.hidden) continue;
    final link = entry.turn;
    final key = link == null
        ? ChatDisplayText.rowKey(session.id, record.id)
        : ChatDisplayText.replyKey(session.id, link.state.id);
    if (key != targetMessageKey) continue;
    final turn = link == null ? null : turnsById[link.state.id];
    final visibleTurn =
        link == null ||
        (turn != null &&
            turn.assistantVisibility == ChatMessageVisibility.visible);
    if (!visibleTurn ||
        (turn != null &&
            (turn.status == ChatTurnStatus.generating ||
                turn.status == ChatTurnStatus.failed))) {
      return null;
    }
    final index = stream.indexOfId(record.id);
    final selection =
        turn?.selectedReply ??
        stream.messageAt(index)?.swipeId ??
        record.swipeId;
    final projection = _projectOrCacheEntry(
      session,
      sessionCache,
      key: key,
      messageId: record.id,
      sourceText: turn?.assistantText ?? record.mes,
      messageIndex: index,
      selection: selection,
      display: display,
    );
    return projection == null
        ? null
        : _withConversationTrigger(projection, conversationSurfaceTriggered);
  }
  return null;
}

ChatSandboxDocumentProjection? _projectOrCacheEntry(
  ChatSession session,
  LinkedHashMap<String, _CachedCardProjection> sessionCache, {
  required String key,
  required String messageId,
  required String sourceText,
  required int messageIndex,
  required int selection,
  required ChatDisplayText? display,
}) {
  final displayedText = _displayedCardText(
    key,
    sourceText,
    display: display,
    sessionId: session.id,
  );
  final cached = sessionCache[key];
  if (cached != null &&
      cached.messageId == messageId &&
      cached.sourceText == sourceText &&
      cached.displayedText == displayedText &&
      cached.selection == selection &&
      cached.messageIndex == messageIndex) {
    sessionCache
      ..remove(key)
      ..[key] = cached;
    return cached.projection;
  }
  final projection = _projectDisplayedMessage(
    key,
    displayedText,
    messageId: messageId,
    messageIndex: messageIndex,
    selection: selection,
  );
  _cacheProjection(
    sessionCache,
    key,
    _CachedCardProjection(
      messageId: messageId,
      sourceText: sourceText,
      displayedText: displayedText,
      selection: selection,
      messageIndex: messageIndex,
      projection: projection,
    ),
  );
  return projection;
}

ChatSandboxDocumentProjection _projectOpeningOrDock(
  ChatSession session,
  ChatMessageStream stream,
  LinkedHashMap<String, _CachedCardProjection> sessionCache, {
  required ChatDisplayText? display,
  required Stopwatch? stopwatch,
  required bool conversationSurfaceTriggered,
  required String? latestDockKey,
  required String? latestDockMessageId,
  required bool includeBackgroundDock,
}) {
  final key = ChatDisplayText.openingKey(session.id);
  final messageId = stream.openingMessageId;
  if (stream.openingVisibility == ChatMessageVisibility.visible &&
      messageId != null) {
    final projection = _projectOrCacheEntry(
      session,
      sessionCache,
      key: key,
      messageId: messageId,
      sourceText: _openingTextOf(session, stream),
      messageIndex: stream.indexOfId(messageId),
      selection: 0,
      display: display,
    );
    if (projection != null) {
      return _finishProjection(
        _withConversationTrigger(projection, conversationSurfaceTriggered),
        stopwatch,
        session,
      );
    }
    if (includeBackgroundDock) {
      return _finishProjection(
        _emptyAt(key, messageId, conversationSurfaceTriggered),
        stopwatch,
        session,
      );
    }
  }
  if (includeBackgroundDock &&
      latestDockKey != null &&
      latestDockMessageId != null) {
    return _finishProjection(
      _emptyAt(
        latestDockKey,
        latestDockMessageId,
        conversationSurfaceTriggered,
      ),
      stopwatch,
      session,
    );
  }
  return _finishProjection(
    _emptyAt(null, null, conversationSurfaceTriggered),
    stopwatch,
    session,
  );
}

bool _hasConversationTrigger(
  String? text,
  RegExp? triggerPattern,
  Iterable<String>? triggerMarkers,
) =>
    text != null &&
    chatMessageHasConversationSurfaceTriggers(
      text,
      triggerPattern: triggerPattern,
      triggerMarkers: triggerMarkers,
    );

ChatSandboxDocumentProjection _withConversationTrigger(
  ChatSandboxDocumentProjection projection,
  bool triggered,
) => (
  messageKey: projection.messageKey,
  messageId: projection.messageId,
  conversationSurfaceTriggered: triggered,
  projection: projection.projection,
  segments: projection.segments,
);

ChatSandboxDocumentProjection _emptyAt(
  String? key,
  String? messageId,
  bool triggered,
) => (
  messageKey: key,
  messageId: messageId,
  conversationSurfaceTriggered: triggered,
  projection: SandboxProjection(messages: const [], renderDepth: 1),
  segments: const [],
);

void _cacheProjection(
  LinkedHashMap<String, _CachedCardProjection> cache,
  String key,
  _CachedCardProjection value,
) {
  cache
    ..remove(key)
    ..[key] = value;
  while (cache.length > 8) {
    cache.remove(cache.keys.first);
  }
  while (_projectionCache.length > 4) {
    _projectionCache.remove(_projectionCache.keys.first);
  }
}

String _displayedCardText(
  String key,
  String rawText, {
  required ChatDisplayText? display,
  required String sessionId,
}) {
  final source = display?.of(key, rawText, sessionId: sessionId) ?? rawText;
  final cached = _normalizedTextCache[source];
  if (cached != null) {
    _normalizedTextCache
      ..remove(source)
      ..[source] = cached;
    return cached;
  }
  final normalized = stripCharacterExpressionMarkers(
    stripVisibleThoughtTags(source),
  );
  _normalizedTextCache[source] = normalized;
  while (_normalizedTextCache.length > 8) {
    _normalizedTextCache.remove(_normalizedTextCache.keys.first);
  }
  return normalized;
}

ChatSandboxDocumentProjection? _projectDisplayedMessage(
  String key,
  String displayedText, {
  required String messageId,
  required int messageIndex,
  required int selection,
}) {
  if (!displayedText.contains('<') || messageIndex < 0) return null;
  final documents = detectFrontendDocuments(
    displayedText,
    extractFromMessage: true,
  );
  final segments = <({int start, int end, String document})>[];
  if (documents.isEmpty) {
    var cursor = 0;
    while (segments.length < 8) {
      final segment = detectInteractiveFrontendSegment(
        displayedText.substring(cursor),
      );
      if (segment == null) break;
      segments.add((
        start: cursor + segment.start,
        end: cursor + segment.end,
        document: segment.document,
      ));
      cursor += segment.end;
    }
  }
  final projectedDocuments = documents.isNotEmpty
      ? documents
      : [for (final segment in segments) segment.document];
  if (projectedDocuments.isEmpty) return null;
  final message = SandboxMessage(
    id: base64Url.encode(utf8.encode(key)).replaceAll('=', ''),
    selection: selection,
    messageIndex: messageIndex,
    text: displayedText,
    documents: projectedDocuments,
  );
  final embeddedSegments =
      <({int start, int end, int frameIndex, String document})>[
        for (final (frameIndex, segment) in segments.indexed)
          (
            start: segment.start,
            end: segment.end,
            frameIndex: frameIndex,
            document: segment.document,
          ),
      ];
  return (
    messageKey: key,
    messageId: messageId,
    conversationSurfaceTriggered: false,
    projection: SandboxProjection(messages: [message], renderDepth: 1),
    segments: List.unmodifiable(embeddedSegments),
  );
}

ChatSandboxDocumentProjection _finishProjection(
  ChatSandboxDocumentProjection projection,
  Stopwatch? stopwatch,
  ChatSession session,
) {
  if (stopwatch != null) {
    stopwatch.stop();
    _ProjectionPerf.record(session.id, stopwatch.elapsedMicroseconds);
  }
  return projection;
}

final class _ProjectionPerf {
  static final Map<String, ({int calls, int totalUs, int maxUs})> _sessions =
      {};

  static void record(String key, int elapsedUs) {
    final old = _sessions[key];
    final calls = (old?.calls ?? 0) + 1;
    final totalUs = (old?.totalUs ?? 0) + elapsedUs;
    final maxUs = elapsedUs > (old?.maxUs ?? 0)
        ? elapsedUs
        : (old?.maxUs ?? elapsedUs);
    _sessions[key] = (calls: calls, totalUs: totalUs, maxUs: maxUs);
    if (calls == 1 || calls % 32 == 0) {
      nyxPerfTrace('projection', {
        'session': key,
        'calls': calls,
        'lastMs': (elapsedUs / 1000).toStringAsFixed(2),
        'avgMs': (totalUs / calls / 1000).toStringAsFixed(2),
        'maxMs': (maxUs / 1000).toStringAsFixed(2),
      });
    }
    if (calls >= 1024) _sessions.remove(key);
  }
}

/// 触发标记取自消息流中最新可见助手消息的原文。
String? latestConversationSurfaceText(
  ChatSession session, {
  ChatMessageStream? streamOverride,
}) {
  final stream = streamOverride ?? session.messageStream;
  final entries = streamOverride == null
      ? session.entries
      : stream.projectEntries();
  final turns = streamOverride == null ? session.turns : stream.projectTurns();
  final turnsById = {for (final turn in turns) turn.id: turn};
  return _latestConversationSurfaceText(session, stream, entries, turnsById);
}

String? _latestConversationSurfaceText(
  ChatSession session,
  ChatMessageStream stream,
  List<ChatMessageStreamEntry> entries,
  Map<String, ChatTurn> turnsById,
) {
  for (final entry in entries.reversed) {
    final record = entry.record;
    if (record.role != ChatMessageRole.assistant || record.hidden) continue;
    final link = entry.turn;
    final turn = link == null ? null : turnsById[link.state.id];
    if (link != null &&
        (turn == null ||
            turn.assistantVisibility != ChatMessageVisibility.visible ||
            turn.status == ChatTurnStatus.failed)) {
      continue;
    }
    return turn?.assistantText ?? record.mes;
  }
  return stream.openingVisibility == ChatMessageVisibility.visible
      ? _openingTextOf(session, stream)
      : null;
}

String _openingTextOf(ChatSession session, ChatMessageStream stream) {
  if (identical(stream, session.messageStream)) return session.openingText;
  if (stream.openingVisibility == ChatMessageVisibility.deleted) return '';
  final id = stream.openingMessageId;
  if (id == null) return '';
  final record = stream.messageAt(stream.indexOfId(id));
  if (record == null) return '';
  final liveId = session.messageStream.openingMessageId;
  final liveRecord = liveId == null
      ? null
      : session.messageStream.messageAt(session.messageStream.indexOfId(liveId));
  if (liveRecord != null &&
      liveRecord.id == record.id &&
      liveRecord.mes == record.mes) {
    return session.openingText;
  }
  return record.mes;
}
