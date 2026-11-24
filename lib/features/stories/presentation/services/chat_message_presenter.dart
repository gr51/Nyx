// 将角色开场白与对话回合映射为三种排版共用的消息组件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_turn.dart';
import '../widgets/chat_dialogue_message.dart';

List<Widget> presentChatMessages({
  required CharacterCard? character,
  required String opening,
  List<ChatTurn> turns = const [],
  List<Widget> fixtures = const [],
}) => [
  if (character != null && opening.trim().isNotEmpty)
    ChatDialogueMessage(
      key: ValueKey('opening:${character.id}'),
      speaker: character.name,
      body: opening,
      isUser: false,
    ),
  ...fixtures,
  for (final turn in turns) ...[
    ChatDialogueMessage(
      key: ValueKey('user:${turn.id}'),
      body: turn.userText,
      isUser: true,
    ),
    ChatDialogueMessage(
      key: ValueKey('assistant:${turn.id}'),
      speaker: character?.name,
      body: turn.assistantText,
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
