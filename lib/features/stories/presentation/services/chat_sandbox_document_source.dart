// 从当前会话的可见消息中提取供插件沙箱使用的文档和消息身份。
import 'dart:convert';

import 'package:nyx/core/platform/script_sandbox/compatibility_projection.dart';
import 'package:nyx/core/platform/script_sandbox/frontend_document_detector.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';

typedef ChatSandboxDocumentProjection = ({
  String? messageKey,
  String? messageId,
  CompatibilityProjection projection,
});

/// 选择最新可见且未在生成的卡片文档，否则尝试开场白。
ChatSandboxDocumentProjection projectChatSandboxDocuments(
  ChatSession session, {
  ChatDisplayText? display,
}) {
  for (final turn in session.turns.reversed) {
    if (turn.assistantVisibility != ChatMessageVisibility.visible ||
        turn.status == ChatTurnStatus.generating) {
      continue;
    }
    final key = ChatDisplayText.replyKey(session.id, turn.id);
    final projection = _projectMessage(
      session,
      key,
      turn.assistantText,
      display: display,
      turn: turn,
    );
    if (projection != null) return projection;
  }

  if (session.openingVisibility == ChatMessageVisibility.visible) {
    final key = ChatDisplayText.openingKey(session.id);
    final projection = _projectMessage(
      session,
      key,
      session.openingText,
      display: display,
    );
    if (projection != null) return projection;
  }

  return (
    messageKey: null,
    messageId: null,
    projection: CompatibilityProjection(messages: const [], renderDepth: 1),
  );
}

ChatSandboxDocumentProjection? _projectMessage(
  ChatSession session,
  String key,
  String rawText, {
  ChatDisplayText? display,
  ChatTurn? turn,
}) {
  final text = display?.of(key, rawText, sessionId: session.id) ?? rawText;
  if (!text.contains('<')) return null;

  final documents = detectFrontendDocuments(text, extractFromMessage: true);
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
  final message = CompatibilityMessage(
    id: base64Url.encode(utf8.encode(key)).replaceAll('=', ''),
    selection: swipe,
    messageIndex: index,
    text: documents.first,
    documents: documents,
  );
  return (
    messageKey: key,
    messageId: messageId,
    projection: CompatibilityProjection(messages: [message], renderDepth: 1),
  );
}
