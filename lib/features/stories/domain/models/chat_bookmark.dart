// 以会话与稳定消息部位定位书签，不缓存正文或数组下标。
import 'chat_message_part.dart';
import 'chat_session.dart';
import 'chat_turn.dart';

final class ChatBookmark {
  const ChatBookmark({required this.sessionId, required this.part, this.turnId});
  final String sessionId;
  final ChatMessagePart part;
  final String? turnId;

  bool existsIn(ChatSession? session) {
    if (session == null || session.id != sessionId) return false;
    if (part == ChatMessagePart.opening) {
      return turnId == null && session.openingVisibility.includedInHistory &&
          session.openingText.trim().isNotEmpty;
    }
    if (turnId == null) return false;
    for (final turn in session.turns) {
      if (turn.id != turnId) continue;
      if (turn.status == ChatTurnStatus.generating) return false;
      return part == ChatMessagePart.user
          ? turn.userVisibility.includedInHistory && turn.userText.trim().isNotEmpty
          : turn.assistantVisibility.includedInHistory && turn.assistantText.trim().isNotEmpty;
    }
    return false;
  }

  @override
  bool operator ==(Object other) => other is ChatBookmark &&
      other.sessionId == sessionId && other.part == part && other.turnId == turnId;
  @override
  int get hashCode => Object.hash(sessionId, part, turnId);
}
