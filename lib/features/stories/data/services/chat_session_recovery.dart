// 恢复中断的选中及替代回复，丢弃空生成槽并按原规则恢复草稿。
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message_stream_writes.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_session_snapshot.dart';

ChatSessionSnapshot recoverChatSession(ChatSessionSnapshot snapshot) {
  var changed = false;
  var interruptedTail = false;
  var restoreDraft = false;
  String? restoredTurnId;
  String? draft;
  var stream = snapshot.messageStream;
  ChatReply interrupted(ChatReply reply) => reply.withReply(
    text: reply.text,
    status: ChatTurnStatus.stopped,
    failure: ChatFailureKind.interrupted,
  ).withRouting(reply.routing?.recoverInterrupted());
  final count = stream.turnLinks.length;
  for (var turnIndex = 0; turnIndex < count; turnIndex++) {
    final original = stream.projectTurnAt(turnIndex);
    final ids = original.assistantCandidateIds;
    for (final (replyIndex, reply) in original.replies.indexed) {
      if (replyIndex == original.selectedReply ||
          reply.status != ChatTurnStatus.generating) {
        continue;
      }
      if (replyIndex < 0 || replyIndex >= ids.length) continue;
      changed = true;
      stream = stream.withCandidate(original.id, ids[replyIndex], interrupted);
    }
    if (turnIndex == count - 1 && original.status == ChatTurnStatus.generating) {
      final selected = original.selectedReply;
      if (selected < 0 || selected >= ids.length) continue;
      if (original.assistantText.isEmpty && original.replies.length > 1) {
        final fallback = selected > 0 ? selected - 1 : 1;
        if (fallback < 0 || fallback >= ids.length) continue;
        changed = true;
        interruptedTail = true;
        // 丢弃空生成槽，变量随候选身份移动；随后选中它之前的候选。
        stream = stream.withoutCandidate(
          original.id,
          ids[selected],
          select: ids[fallback],
        );
      } else {
        changed = true;
        interruptedTail = true;
        stream = stream.withCandidate(original.id, ids[selected], interrupted);
        final turn = stream.projectTurnAt(turnIndex);
        restoreDraft =
            turn.userVisibility.includedInHistory && snapshot.draft.isEmpty;
        draft = turn.userText;
        restoredTurnId = turn.id;
      }
    }
  }
  if (!changed) {
    return snapshot;
  }
  return snapshot.copyWith(
    messageStream: stream,
    draft: restoreDraft ? draft : null,
    restoredTurnId: restoreDraft ? restoredTurnId : null,
    failure: interruptedTail ? ChatFailureKind.interrupted : null,
    wasInterrupted: true,
  );
}
