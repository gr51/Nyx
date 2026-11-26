// 从可追溯的当前尾部复制全部替代回复与选择，映射身份但不倒退世界书时钟。
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import '../models/chat_routing.dart';
import '../models/chat_session_snapshot.dart';
import '../models/chat_turn.dart';

bool canForkTail(ChatSessionSnapshot source, String turnId) {
  final tail = source.turns.lastOrNull;
  return tail != null && tail.id == turnId && tail.status == ChatTurnStatus.complete &&
      tail.userVisibility.includedInHistory && tail.assistantVisibility.includedInHistory &&
      tail.assistantText.trim().isNotEmpty &&
      (source.worldbookTiming == null || source.worldbookTiming!.turnId == tail.id) &&
      !source.turns.any((turn) => turn.replies.any((reply) =>
        reply.status == ChatTurnStatus.generating ||
        (reply.routing?.attempts.any((attempt) => attempt.result == ChatRouteResult.pending) ?? false)));
}

ChatSessionSnapshot? forkChatSession(ChatSessionSnapshot source, {required String turnId,
    required String Function(String) nextId, required DateTime now}) {
  // Only the last physical turn has a timing checkpoint. Earlier boundaries
  // must wait for per-turn timing archives; never substitute the latest state.
  if (!canForkTail(source, turnId)) return null;
  final copied = [for (final turn in source.turns) ChatTurn.withReplies(id: nextId('turn'),
    userText: turn.userText, replies: turn.replies, selectedReply: turn.selectedReply,
    userVisibility: turn.userVisibility, assistantVisibility: turn.assistantVisibility)];
  final timing = source.worldbookTiming;
  return ChatSessionSnapshot(id: nextId('session'), character: source.character,
    opening: source.opening, openingVisibility: source.openingVisibility,
    createdAt: now.toUtc(), updatedAt: now.toUtc(), revision: 1,
    customTitle: source.customTitle, sessionNote: source.sessionNote,
    characterOverrides: source.characterOverrides, samplingOverrides: source.samplingOverrides,
    modelTarget: source.modelTarget, personaId: source.personaId, appearanceOverrides: source.appearanceOverrides,
    resources: source.resources, worldbookSettings: source.worldbookSettings,
    worldbookTiming: timing == null ? null : WorldbookTimingCheckpoint(turnId: copied.last.id,
      before: timing.before, after: timing.after), turns: copied);
}
