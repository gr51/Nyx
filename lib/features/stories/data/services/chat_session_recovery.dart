// 恢复中断的选中及替代回复，丢弃空生成槽并按原规则恢复草稿。
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';

ChatSessionSnapshot recoverChatSession(ChatSessionSnapshot snapshot) {
  var changed = false;
  var interruptedTail = false;
  var restoreDraft = false;
  String? restoredTurnId;
  String? draft;
  String? discardedSwipeTurnId;
  final turns = <ChatTurn>[];
  for (final (turnIndex, original) in snapshot.turns.indexed) {
    var turn = original;
    for (final (replyIndex, reply) in original.replies.indexed) {
      if (replyIndex == original.selectedReply || reply.status != ChatTurnStatus.generating) {
        continue;
      }
      changed = true;
      turn = turn.replaceReply(reply.withReply(
        text: reply.text,
        status: ChatTurnStatus.stopped,
        failure: ChatFailureKind.interrupted,
      ).withRouting(reply.routing?.recoverInterrupted()), replyIndex);
    }
    if (turnIndex == snapshot.turns.length - 1 && turn.status == ChatTurnStatus.generating) {
      changed = true;
      interruptedTail = true;
      if (turn.assistantText.isEmpty && turn.replies.length > 1) {
        discardedSwipeTurnId = turn.id;
        final previous = turn.selectedReply > 0 ? turn.selectedReply - 1 : 0;
        turn = turn.deleteReply().selectReply(previous);
      } else {
        turn = turn.withReply(
          text: turn.assistantText,
          status: ChatTurnStatus.stopped,
          failure: ChatFailureKind.interrupted,
        ).withRouting(turn.routing?.recoverInterrupted());
        restoreDraft = turn.userVisibility.includedInHistory && snapshot.draft.isEmpty;
        draft = turn.userText;
        restoredTurnId = turn.id;
      }
    }
    turns.add(turn);
  }
  if (!changed) {
    return snapshot;
  }
  final originalStream = snapshot.messageStream;
  final stream = discardedSwipeTurnId == null
      ? originalStream
      : originalStream.removeSelectedReply(discardedSwipeTurnId);
  return snapshot.copyWith(
    // 先按被丢弃的索引移动元数据，再合并恢复后的状态与选中位置。
    messageStream: stream.reconcile(
      opening: snapshot.opening,
      openingVisibility: snapshot.openingVisibility,
      turns: turns,
      characterName: snapshot.character.name,
      createdAt: snapshot.createdAt,
    ),
    draft: restoreDraft ? draft : null,
    restoredTurnId: restoreDraft ? restoredTurnId : null,
    failure: interruptedTail ? ChatFailureKind.interrupted : null,
    wasInterrupted: true,
  );
}
