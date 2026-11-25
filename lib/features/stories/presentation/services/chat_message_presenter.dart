// 将角色开场白与对话回合映射为三种排版共用的消息组件，正文可经显示规则改写。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_turn.dart';
import '../view_models/chat_display_text.dart';
import '../widgets/chat_dialogue_message.dart';

/// [display] and [sessionId] together show every message the way the
/// session's rules for display have it; without them it shows as kept.
List<Widget> presentChatMessages({
  required CharacterCard? character,
  required String opening,
  List<ChatTurn> turns = const [],
  List<Widget> fixtures = const [],
  ChatDisplayText? display,
  String? sessionId,
}) {
  String shown(String Function(String sessionId) key, String text) =>
      display == null || sessionId == null
      ? text
      : display.of(key(sessionId), text);
  return [
    if (character != null && opening.trim().isNotEmpty)
      ChatDialogueMessage(
        key: ValueKey('opening:${character.id}'),
        speaker: character.name,
        body: shown(ChatDisplayText.openingKey, opening),
        isUser: false,
      ),
    ...fixtures,
    for (final turn in turns) ...[
      ChatDialogueMessage(
        key: ValueKey('user:${turn.id}'),
        body: shown(
          (id) => ChatDisplayText.userKey(id, turn.id),
          turn.userText,
        ),
        isUser: true,
      ),
      ChatDialogueMessage(
        key: ValueKey('assistant:${turn.id}'),
        speaker: character?.name,
        body: shown(
          (id) => ChatDisplayText.replyKey(id, turn.id),
          turn.assistantText,
        ),
        isUser: false,
        statusLabel: switch (turn.status) {
          ChatTurnStatus.generating => '正在回复…',
          ChatTurnStatus.stopped => '已停止，回复未完成',
          ChatTurnStatus.failed => '回复失败，可重试',
          ChatTurnStatus.truncated => '回复未完成',
          ChatTurnStatus.complete => null,
        },
      ),
    ],
  ];
}
