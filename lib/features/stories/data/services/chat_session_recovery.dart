// 将磁盘上未结束的生成恢复为可重试的中断状态，不启动任何请求。
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';

ChatSessionSnapshot recoverChatSession(ChatSessionSnapshot snapshot) {
  if (snapshot.turns.isEmpty ||
      snapshot.turns.last.status != ChatTurnStatus.generating) {
    return snapshot;
  }
  final interrupted = snapshot.turns.last;
  final restoreDraft = snapshot.draft.isEmpty;
  return ChatSessionSnapshot(
    id: snapshot.id,
    character: snapshot.character,
    opening: snapshot.opening,
    createdAt: snapshot.createdAt,
    updatedAt: snapshot.updatedAt,
    revision: snapshot.revision,
    modelTarget: snapshot.modelTarget,
    appearanceOverrides: snapshot.appearanceOverrides,
    resources: snapshot.resources,
    pluginGrants: snapshot.pluginGrants,
    turns: [
      ...snapshot.turns.take(snapshot.turns.length - 1),
      interrupted
          .withReply(
            text: interrupted.assistantText,
            status: ChatTurnStatus.stopped,
            failure: ChatFailureKind.interrupted,
          )
          .withRouting(interrupted.routing?.recoverInterrupted()),
    ],
    draft: restoreDraft ? interrupted.userText : snapshot.draft,
    restoredTurnId: restoreDraft ? interrupted.id : snapshot.restoredTurnId,
    failure: ChatFailureKind.interrupted,
    routingCursors: snapshot.routingCursors,
    wasInterrupted: true,
  );
}
