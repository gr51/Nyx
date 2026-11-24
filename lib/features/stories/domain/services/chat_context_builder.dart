// 从角色快照、开场白与当前会话的完整回合构建生成上下文，排除未完成回复。
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../models/chat_message.dart';
import '../models/chat_turn.dart';

List<ChatMessage> buildChatContext({
  required CharacterCard character,
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
}) {
  String expand(String value) => value.replaceAll('{{char}}', character.name);
  final context = [
    '请扮演以下角色，与用户进行对话。不要替用户决定行动或编写用户的回复。',
    '角色：${character.name}',
    if (character.description.trim().isNotEmpty)
      '描述：${expand(character.description)}',
    if (character.personality.trim().isNotEmpty)
      '人格：${expand(character.personality)}',
    if (character.scenario.trim().isNotEmpty)
      '场景：${expand(character.scenario)}',
  ].join('\n\n');
  final result = <ChatMessage>[
    ChatMessage(role: ChatMessageRole.system, content: context),
    if (opening.trim().isNotEmpty)
      ChatMessage(role: ChatMessageRole.assistant, content: opening),
  ];
  for (final turn in turns) {
    if (turn.id == pending.id) break;
    if (turn.status != ChatTurnStatus.complete) continue;
    result.add(ChatMessage(role: ChatMessageRole.user, content: turn.userText));
    result.add(
      ChatMessage(role: ChatMessageRole.assistant, content: turn.assistantText),
    );
  }
  result.add(
    ChatMessage(role: ChatMessageRole.user, content: pending.userText),
  );
  return List.unmodifiable(result);
}
