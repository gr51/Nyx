// 按稳定消息目标批量变换可见性，保留回合与回复身份。
import '../models/chat_message_part.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_session.dart';
import '../models/chat_turn.dart';

/// Applies [visibility] to each captured target in [targets] and returns a
/// detached turn list plus opening state. Targets identify turns by id and
/// part, so one invalid target is ignored without shifting later positions.
ChatBatchVisibilityResult applyChatBatchVisibility({
  required ChatSession session,
  required List<ChatBatchVisibilityTarget> targets,
  required ChatMessageVisibility visibility,
}) {
  var opening = session.openingVisibility;
  var openingText = session.opening;
  var turns = List<ChatTurn>.of(session.turns);
  final indices = <String, int>{
    for (final (index, turn) in turns.indexed) turn.id: index,
  };

  for (final target in targets) {
    if (target.part == ChatMessagePart.opening) {
      if (opening == ChatMessageVisibility.deleted) continue;
      opening = visibility;
      if (visibility == ChatMessageVisibility.deleted) openingText = '';
      continue;
    }
    final index = indices[target.turnId];
    if (index == null) continue;
    final turn = turns[index];
    if (turn.status == ChatTurnStatus.generating ||
        (target.part == ChatMessagePart.user &&
            turn.userVisibility == ChatMessageVisibility.deleted) ||
        (target.part == ChatMessagePart.assistant &&
            turn.assistantVisibility == ChatMessageVisibility.deleted)) {
      continue;
    }
    turns[index] = turn.withVisibility(
      user: target.part == ChatMessagePart.user ? visibility : null,
      assistant: target.part == ChatMessagePart.assistant ? visibility : null,
    );
  }

  return ChatBatchVisibilityResult(
    openingVisibility: opening,
    opening: openingText,
    turns: List.unmodifiable(turns),
  );
}

final class ChatBatchVisibilityTarget {
  const ChatBatchVisibilityTarget({required this.part, this.turnId});

  final ChatMessagePart part;
  final String? turnId;
}

final class ChatBatchVisibilityResult {
  const ChatBatchVisibilityResult({
    required this.openingVisibility,
    required this.opening,
    required this.turns,
  });

  final ChatMessageVisibility openingVisibility;
  final String opening;
  final List<ChatTurn> turns;
}
