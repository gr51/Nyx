// 按可追溯尾回合的规范流边界复制消息和全部替代回复，重绑归档身份并保留世界书时钟。
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';

import '../models/chat_message_stream.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_routing.dart';
import '../models/chat_session_snapshot.dart';
import '../models/chat_turn.dart';

bool canForkTail(
  ChatSessionSnapshot source,
  String turnId, {
  String? assistantMessageId,
  int? swipeId,
}) => _canForkTail(
  source,
  source.messageStream,
  turnId,
  assistantMessageId,
  swipeId,
);

bool _canForkTail(
  ChatSessionSnapshot source,
  ChatMessageStream stream,
  String turnId,
  String? assistantMessageId,
  int? swipeId,
) {
  final tail = source.turns.lastOrNull;
  final link = stream.turnLinks.lastOrNull;
  if (tail == null ||
      tail.id != turnId ||
      link == null ||
      link.state.id != turnId) {
    return false;
  }
  final assistant = stream.messageAt(stream.indexOfId(link.assistantMessageId));
  if (assistant == null ||
      (assistantMessageId != null && assistant.id != assistantMessageId) ||
      (swipeId != null && assistant.swipeId != swipeId)) {
    return false;
  }
  final timing = source.worldbookTiming;
  return tail.status == ChatTurnStatus.complete &&
      (tail.userVisibility.includedInHistory || link.userMessageId == null) &&
      tail.assistantVisibility.includedInHistory &&
      assistant.mes.trim().isNotEmpty &&
      (timing == null || timing.turnId == tail.id) &&
      // 旧链接的回复状态可能与候选数不一致，不能漏掉投影未显示的待定状态。
      !stream.turnLinks.any(
        (link) => link.state.replies.any(
          (reply) =>
              reply.status == ChatTurnStatus.generating ||
              (reply.routing?.attempts.any(
                    (attempt) => attempt.result == ChatRouteResult.pending,
                  ) ??
                  false),
        ),
      );
}

ChatSessionSnapshot? forkChatSession(
  ChatSessionSnapshot source, {
  required String turnId,
  String? assistantMessageId,
  int? swipeId,
  required String Function(String) nextId,
  required DateTime now,
}) {
  final stream = source.messageStream;
  // 只有尾部投影回合可对应时序检查点，不能用最新状态替代较早边界。
  if (!_canForkTail(source, stream, turnId, assistantMessageId, swipeId)) {
    return null;
  }
  // 独立消息也占据规范流位置：保留目标前缀，排除目标助手消息之后的所有记录。
  final boundary = stream.indexOfId(stream.turnLinks.last.assistantMessageId);
  final messages = stream.messages.sublist(0, boundary + 1);
  final copied = [
    for (final turn in source.turns)
      ChatTurn.withReplies(
        id: nextId('turn'),
        userText: turn.userText,
        replies: turn.replies,
        assistantCandidateIds: turn.assistantCandidateIds,
        selectedReply: turn.selectedReply,
        userVisibility: turn.userVisibility,
        assistantVisibility: turn.assistantVisibility,
      ),
  ];
  final timing = source.worldbookTiming;
  final messageIds = <String, String>{
    for (final message in messages) message.id: nextId('msg'),
  };
  final openingMessageId = messageIds[stream.openingMessageId];
  final copiedStream = ChatMessageStream(
    messages: [
      for (final message in messages)
        message.copyWith(id: messageIds[message.id]!),
    ],
    openingMessageId: openingMessageId,
    openingVisibility: openingMessageId == null
        ? ChatMessageVisibility.visible
        : stream.openingVisibility,
    turnLinks: [
      for (var i = 0; i < copied.length; i++)
        ChatTurnLink(
          state: copied[i],
          userMessageId: messageIds[stream.turnLinks[i].userMessageId],
          assistantMessageId:
              messageIds[stream.turnLinks[i].assistantMessageId]!,
        ),
    ],
    chatMetadata: stream.chatMetadata,
    characterVariables: stream.characterVariables,
  );
  return ChatSessionSnapshot(
    id: nextId('session'),
    character: source.character,
    opening: copiedStream.opening?.mes ?? '',
    openingVisibility: copiedStream.openingVisibility,
    createdAt: now.toUtc(),
    updatedAt: now.toUtc(),
    revision: 1,
    customTitle: source.customTitle,
    sessionNote: source.sessionNote,
    storyScript: source.storyScript,
    characterOverrides: source.characterOverrides,
    samplingOverrides: source.samplingOverrides,
    modelTarget: source.modelTarget,
    thinkingModeOverride: source.thinkingModeOverride,
    personaId: source.personaId,
    appearanceOverrides: source.appearanceOverrides,
    resources: source.resources,
    worldbookSettings: source.worldbookSettings,
    group: source.group,
    pluginGenerationMode: source.pluginGenerationMode,
    worldbookTiming: timing == null
        ? null
        : WorldbookTimingCheckpoint(
            turnId: copied.last.id,
            before: timing.before,
            after: timing.after,
          ),
    turns: copied,
    messageStream: copiedStream,
  );
}
