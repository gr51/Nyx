// 定义聊天规范消息切片，保留原始顺序、开场、候选和关联回合。
import 'package:flutter/foundation.dart' show listEquals;

import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import 'chat_variable_state.dart'
    show sameChatSnapshotValue, hashChatSnapshotValue;

/// 用户点击发送后、正式回合落盘前的临时 UI 投影，不改写会话消息流。
final class ChatPendingTurnPreview {
  const ChatPendingTurnPreview({
    required this.text,
    this.images = const [],
  });

  final String text;
  final List<ChatImageAttachment> images;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatPendingTurnPreview &&
          text == other.text &&
          listEquals(images, other.images);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(images));
}

final class ChatMessageStreamState {
  ChatMessageStreamState.fromSession(
    ChatSession? session, {
    this.pendingTurn,
    ChatMessageStream? streamOverride,
  }) : sessionId = session?.id,
       _stream = streamOverride ?? session?.messageStream,
       opening = _openingText(session, streamOverride);

  static String _openingText(
    ChatSession? session,
    ChatMessageStream? streamOverride,
  ) {
    if (session == null) return '';
    if (streamOverride == null ||
        identical(streamOverride, session.messageStream)) {
      return session.openingText;
    }
    if (streamOverride.openingVisibility == ChatMessageVisibility.deleted) {
      return '';
    }
    final id = streamOverride.openingMessageId;
    if (id == null) return '';
    final record = streamOverride.messageAt(streamOverride.indexOfId(id));
    if (record == null) return '';
    final liveId = session.messageStream.openingMessageId;
    final liveRecord = liveId == null
        ? null
        : session.messageStream.messageAt(
            session.messageStream.indexOfId(liveId),
          );
    if (liveRecord != null &&
        liveRecord.id == record.id &&
        liveRecord.mes == record.mes) {
      return session.openingText;
    }
    return record.mes;
  }

  final String? sessionId;
  final String opening;
  final ChatMessageStream? _stream;
  final ChatPendingTurnPreview? pendingTurn;
  // 只在消费者实际需要时从捕获的规范流构造，避免无关通知复制整段历史。
  late final List<ChatMessageStreamEntry> entries =
      _stream?.projectEntries() ?? const [];
  late final List<ChatTurn> turns = _stream?.projectTurns() ?? const [];

  List<ChatMessageRecord> get messages => _stream?.messages ?? const [];
  String? get openingMessageId => _stream?.openingMessageId;
  ChatMessageVisibility get openingVisibility =>
      _stream?.openingVisibility ?? ChatMessageVisibility.visible;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessageStreamState &&
          sessionId == other.sessionId &&
          opening == other.opening &&
          pendingTurn == other.pendingTurn &&
          (identical(_stream, other._stream) ||
              openingMessageId == other.openingMessageId &&
                  openingVisibility == other.openingVisibility &&
                  _sameItems(messages, other.messages, _sameMessage) &&
                  _sameItems(_links, other._links, _sameLink));

  @override
  int get hashCode => Object.hash(
    sessionId,
    opening,
    pendingTurn,
    openingMessageId,
    openingVisibility,
    Object.hashAll(messages.map(_messageHash)),
    Object.hashAll(_links.map(_linkHash)),
  );

  List<ChatTurnLink> get _links => _stream?.turnLinks ?? const [];
}

bool _sameItems<T>(List<T> a, List<T> b, bool Function(T, T) equals) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!equals(a[i], b[i])) return false;
  }
  return true;
}

bool _sameMessage(ChatMessageRecord a, ChatMessageRecord b) =>
    identical(a, b) ||
    a.id == b.id &&
        a.role == b.role &&
        a.name == b.name &&
        a.hidden == b.hidden &&
        a.createdAt == b.createdAt &&
        a.swipeId == b.swipeId &&
        listEquals(a.swipes, b.swipes) &&
        listEquals(a.candidateIds, b.candidateIds) &&
        sameChatSnapshotValue(a.variables, b.variables) &&
        sameChatSnapshotValue(a.swipeInfo, b.swipeInfo) &&
        sameChatSnapshotValue(a.extra, b.extra);

int _messageHash(ChatMessageRecord message) => Object.hash(
  message.id,
  message.role,
  message.name,
  message.hidden,
  message.createdAt,
  message.swipeId,
  Object.hashAll(message.swipes),
  Object.hashAll(message.candidateIds),
  hashChatSnapshotValue(message.variables),
  hashChatSnapshotValue(message.swipeInfo),
  hashChatSnapshotValue(message.extra),
);

bool _sameLink(ChatTurnLink a, ChatTurnLink b) =>
    identical(a, b) ||
    a.userMessageId == b.userMessageId &&
        a.assistantMessageId == b.assistantMessageId &&
        a.state.id == b.state.id &&
        a.state.selectedReply == b.state.selectedReply &&
        a.state.userVisibility == b.state.userVisibility &&
        a.state.assistantVisibility == b.state.assistantVisibility &&
        listEquals(
          a.state.assistantCandidateIds,
          b.state.assistantCandidateIds,
        ) &&
        _sameItems(a.state.replies, b.state.replies, _sameReply);

int _linkHash(ChatTurnLink link) => Object.hash(
  link.userMessageId,
  link.assistantMessageId,
  link.state.id,
  link.state.selectedReply,
  link.state.userVisibility,
  link.state.assistantVisibility,
  Object.hashAll(link.state.assistantCandidateIds),
  Object.hashAll(link.state.replies.map(_replyHash)),
);

// 持久化恢复会重建路由与失败对象，按字段比较才能过滤等值消息流通知。
bool _sameReply(ChatReply a, ChatReply b) =>
    identical(a, b) ||
    a.text == b.text &&
        a.status == b.status &&
        a.failure == b.failure &&
        a.sampling == b.sampling &&
        listEquals(a.resourcePins, b.resourcePins) &&
        listEquals(a.variableReleaseRanges, b.variableReleaseRanges) &&
        _sameRouting(a.routing, b.routing);

int _replyHash(ChatReply reply) => Object.hash(
  reply.text,
  reply.status,
  reply.failure,
  reply.sampling,
  reply.resourcePins == null ? null : Object.hashAll(reply.resourcePins!),
  Object.hashAll(reply.variableReleaseRanges),
  _routingHash(reply.routing),
);

bool _sameRouting(ChatTurnRouting? a, ChatTurnRouting? b) =>
    identical(a, b) ||
    a != null &&
        b != null &&
        a.target == b.target &&
        a.strategy == b.strategy &&
        a.groupVersion == b.groupVersion &&
        a.rotationIndex == b.rotationIndex &&
        _sameItems(a.attempts, b.attempts, _sameAttempt);

int? _routingHash(ChatTurnRouting? routing) => routing == null
    ? null
    : Object.hash(
        routing.target,
        routing.strategy,
        routing.groupVersion,
        routing.rotationIndex,
        Object.hashAll(routing.attempts.map(_attemptHash)),
      );

bool _sameAttempt(ChatRouteAttempt a, ChatRouteAttempt b) =>
    identical(a, b) ||
    a.reference == b.reference &&
        a.result == b.result &&
        a.failure?.kind == b.failure?.kind &&
        a.failure?.phase == b.failure?.phase &&
        a.failure?.statusCode == b.failure?.statusCode;

int _attemptHash(ChatRouteAttempt attempt) => Object.hash(
  attempt.reference,
  attempt.result,
  attempt.failure?.kind,
  attempt.failure?.phase,
  attempt.failure?.statusCode,
);
