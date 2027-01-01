// 以消息记录更新重建消息流，并同步关联回合的可见性与回复投影。
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_reply.dart';
import '../models/chat_turn.dart';

ChatMessageStream replaceChatMessageStreamRecord(
  ChatMessageStream stream,
  ChatMessageRecord updated,
) {
  final id = updated.id;
  final index = stream.indexOfId(id);
  if (index < 0) return stream;
  final old = stream.messageAt(index)!;
  final hidden = updated.hidden;
  final visibility = hidden
      ? ChatMessageVisibility.hidden
      : ChatMessageVisibility.visible;
  final opening = stream.openingMessageId == id;
  final links = [
    for (final link in stream.turnLinks)
      if (link.userMessageId == id || link.assistantMessageId == id)
        ChatTurnLink(
          state: ChatTurn.withReplies(
            id: link.state.id,
            userText: '',
            replies: link.assistantMessageId != id
                ? link.state.replies
                : [
                    for (final (index, text) in updated.swipes.indexed)
                      if (link.state.assistantCandidateIds
                              .contains(updated.candidateIds[index]) &&
                          old.candidateIds.contains(updated.candidateIds[index]))
                        link.state.replies[link.state.assistantCandidateIds
                            .indexOf(updated.candidateIds[index])]
                            .withText(old.swipes[old.candidateIds
                                .indexOf(updated.candidateIds[index])])
                            .withEditedText(text)
                      else
                        ChatReply(
                          status: text.trim().isEmpty
                              ? ChatTurnStatus.stopped
                              : ChatTurnStatus.complete,
                        ),
                  ],
            assistantCandidateIds: link.assistantMessageId == id
                ? updated.candidateIds
                : link.state.assistantCandidateIds,
            selectedReply: link.assistantMessageId == id
                ? updated.swipeId
                : link.state.selectedReply,
            userVisibility: link.userMessageId == id
                ? visibility
                : link.state.userVisibility,
            assistantVisibility: link.assistantMessageId == id
                ? visibility
                : link.state.assistantVisibility,
          ),
          userMessageId: link.userMessageId,
          assistantMessageId: link.assistantMessageId,
        )
      else
        link,
  ];
  return ChatMessageStream(
    messages: [
      for (final item in stream.messages) item.id == id ? updated : item,
    ],
    turnLinks: links,
    openingMessageId: stream.openingMessageId,
    openingVisibility: opening && hidden != old.hidden
        ? visibility
        : stream.openingVisibility,
    chatMetadata: stream.chatMetadata,
    characterVariables: stream.characterVariables,
  );
}
