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
  bool mvuHit,
  SandboxProjection projection,
});

/// 协议常量只决定是否需要插件表面，不解释作者自定义标签或变量指令。
bool chatMessageHasMvuMarkers(String text) => _mvuMarkers.hasMatch(text);

final _mvuMarkers = RegExp(
  r'<StatusPlaceHolderImpl/>|<UpdateVariable>|</UpdateVariable>',
  caseSensitive: false,
);

/// 选择最新可见且未在生成的卡片文档，否则尝试开场白。
ChatSandboxDocumentProjection projectChatSandboxDocuments(
  ChatSession session, {
  ChatDisplayText? display,
}) {
  final mvuHit = _latestMvuHit(session);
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
    if (projection != null) {
      return (
        messageKey: projection.messageKey,
        messageId: projection.messageId,
        mvuHit: mvuHit,
        projection: projection.projection,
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
        mvuHit: mvuHit,
        projection: projection.projection,
      );
    }
  }

  return (
    messageKey: null,
    messageId: null,
    mvuHit: mvuHit,
    projection: SandboxProjection(messages: const [], renderDepth: 1),
  );
}

/// 变量指令取最新可见回复，用于判断是否继续沿用对话文档表面。
bool _latestMvuHit(ChatSession session) {
  for (final turn in session.turns.reversed) {
    if (turn.assistantVisibility != ChatMessageVisibility.visible) continue;
    return chatMessageHasMvuMarkers(turn.assistantText);
  }
  return session.openingVisibility == ChatMessageVisibility.visible &&
      chatMessageHasMvuMarkers(session.openingText);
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
    mvuHit: false,
    projection: SandboxProjection(messages: [message], renderDepth: 1),
  );
}
