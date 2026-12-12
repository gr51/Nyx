// 从当前会话的可见消息中提取供插件沙箱使用的文档和消息身份。
import 'dart:convert';

import 'package:nyx/core/platform/script_sandbox/sandbox_projection.dart';
import 'package:nyx/core/platform/script_sandbox/frontend_document_detector.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';

typedef ChatSandboxDocumentProjection = ({
  String? messageKey,
  String? messageId,
  bool conversationSurfaceTriggered,
  SandboxProjection projection,
});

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

/// 选择最新可见且未在生成的卡片文档，否则尝试开场白。
/// 当 [includeBackgroundDock] 为真且最新可见消息本身不含内嵌 HTML 文档时，
/// 仍将后台脚本停靠区挂到该最新消息楼层，避免悬浮控件留在已滚出视口的旧楼层或离屏隐藏。
ChatSandboxDocumentProjection projectChatSandboxDocuments(
  ChatSession session, {
  ChatDisplayText? display,
  bool includeBackgroundDock = false,
  RegExp? triggerPattern,
  Iterable<String>? triggerMarkers,
}) {
  final conversationSurfaceTriggered = _latestConversationSurfaceTrigger(
    session,
    triggerPattern: triggerPattern,
    triggerMarkers: triggerMarkers,
  );
  String? latestDockKey;
  String? latestDockMessageId;
  for (final turn in session.turns.reversed) {
    if (turn.assistantVisibility != ChatMessageVisibility.visible ||
        turn.status == ChatTurnStatus.generating ||
        turn.status == ChatTurnStatus.failed) {
      continue;
    }
    final key = ChatDisplayText.replyKey(session.id, turn.id);
    if (latestDockKey == null) {
      latestDockKey = key;
      latestDockMessageId = session.messageStream.turnLinks
          .where((link) => link.state.id == turn.id)
          .firstOrNull
          ?.assistantMessageId;
    }
    final projection = _projectMessage(
      session,
      key,
      turn.assistantText,
      display: display,
      turn: turn,
    );
    if (projection != null) {
      return (
        messageKey: projection.messageKey,
        messageId: projection.messageId,
        conversationSurfaceTriggered: conversationSurfaceTriggered,
        projection: projection.projection,
      );
    }
    if (includeBackgroundDock && latestDockMessageId != null) {
      return (
        messageKey: latestDockKey,
        messageId: latestDockMessageId,
        conversationSurfaceTriggered: conversationSurfaceTriggered,
        projection: SandboxProjection(messages: const [], renderDepth: 1),
      );
    }
  }

  if (session.openingVisibility == ChatMessageVisibility.visible) {
    final key = ChatDisplayText.openingKey(session.id);
    final projection = _projectMessage(
      session,
      key,
      session.openingText,
      display: display,
    );
    if (projection != null) {
      return (
        messageKey: projection.messageKey,
        messageId: projection.messageId,
        conversationSurfaceTriggered: conversationSurfaceTriggered,
        projection: projection.projection,
      );
    }
    final openingId = session.messageStream.openingMessageId;
    if (includeBackgroundDock && openingId != null) {
      return (
        messageKey: key,
        messageId: openingId,
        conversationSurfaceTriggered: conversationSurfaceTriggered,
        projection: SandboxProjection(messages: const [], renderDepth: 1),
      );
    }
  }

  return (
    messageKey: null,
    messageId: null,
    conversationSurfaceTriggered: conversationSurfaceTriggered,
    projection: SandboxProjection(messages: const [], renderDepth: 1),
  );
}

/// 检查最新可见回复是否命中触发条件，用于判断是否继续沿用对话文档表面。
bool _latestConversationSurfaceTrigger(
  ChatSession session, {
  RegExp? triggerPattern,
  Iterable<String>? triggerMarkers,
}) {
  for (final turn in session.turns.reversed) {
    if (turn.assistantVisibility != ChatMessageVisibility.visible ||
        turn.status == ChatTurnStatus.failed) {
      continue;
    }
    return chatMessageHasConversationSurfaceTriggers(
      turn.assistantText,
      triggerPattern: triggerPattern,
      triggerMarkers: triggerMarkers,
    );
  }
  return session.openingVisibility == ChatMessageVisibility.visible &&
      chatMessageHasConversationSurfaceTriggers(
        session.openingText,
        triggerPattern: triggerPattern,
        triggerMarkers: triggerMarkers,
      );
}

ChatSandboxDocumentProjection? _projectMessage(
  ChatSession session,
  String key,
  String rawText, {
  ChatDisplayText? display,
  ChatTurn? turn,
}) {
  final displayedText =
      display?.of(key, rawText, sessionId: session.id) ?? rawText;
  if (!displayedText.contains('<')) return null;

  final documents = detectFrontendDocuments(
    displayedText,
    extractFromMessage: true,
  );
  if (documents.isEmpty) return null;
  final stream = session.messageStream;
  final messageId = turn == null
      ? stream.openingMessageId
      : stream.turnLinks
            .where((link) => link.state.id == turn.id)
            .firstOrNull
            ?.assistantMessageId;
  final index = messageId == null ? -1 : stream.indexOfId(messageId);
  if (messageId == null || index < 0) return null;
  final swipe = stream.messageAt(index)?.swipeId ?? turn?.selectedReply ?? 0;
  final message = SandboxMessage(
    id: base64Url.encode(utf8.encode(key)).replaceAll('=', ''),
    selection: swipe,
    messageIndex: index,
    text: displayedText,
    documents: documents,
  );
  return (
    messageKey: key,
    messageId: messageId,
    conversationSurfaceTriggered: false,
    projection: SandboxProjection(messages: [message], renderDepth: 1),
  );
}
