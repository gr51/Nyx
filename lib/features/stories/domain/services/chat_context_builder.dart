// 从角色快照、开场白与当前会话的完整回合构建生成上下文，排除未完成回复。
import 'dart:math' as math;

import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';

import '../models/chat_message.dart';
import '../models/chat_turn.dart';

const _defaultInstruction = '请扮演以下角色，与用户进行对话。不要替用户决定行动或编写用户的回复。';
const _exampleHeading = '[示例对话]';
const _newChatHeading = '[开始新的对话]';
final _exampleSeparator = RegExp('<START>', caseSensitive: false);
final _originalMacro = RegExp(r'\{\{original\}\}', caseSensitive: false);

/// Builds the part of a request that resources may still extend: character
/// definition, example dialogue, greeting, completed history and the prompt.
///
/// The result always ends in the current user prompt. Card notes that belong
/// inside or after the history are added later by [applyCharacterInjections].
List<ChatMessage> buildChatContext({
  required CharacterCard character,
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
}) {
  String expand(String value) => _expand(value, character);
  // A card may bring its own main instruction and wrap ours via {{original}}.
  final cardInstruction = character.systemPrompt.trim();
  final context = [
    cardInstruction.isEmpty
        ? _defaultInstruction
        : expand(cardInstruction)
              .replaceAll(_originalMacro, _defaultInstruction),
    '角色：${character.name}',
    if (character.description.trim().isNotEmpty)
      '描述：${expand(character.description)}',
    if (character.personality.trim().isNotEmpty)
      '人格：${expand(character.personality)}',
    if (character.scenario.trim().isNotEmpty)
      '场景：${expand(character.scenario)}',
  ].join('\n\n');
  final examples = _exampleBlocks(expand(character.messageExample));
  final result = <ChatMessage>[
    ChatMessage(role: ChatMessageRole.system, content: context),
    if (examples.isNotEmpty) ...[
      ChatMessage(
        role: ChatMessageRole.system,
        content: [for (final block in examples) '$_exampleHeading\n$block']
            .join('\n\n'),
      ),
      // Marks where the samples end, so they are not read as real history.
      const ChatMessage(role: ChatMessageRole.system, content: _newChatHeading),
    ],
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

/// Adds the card's depth note and post-history instructions to a request that
/// is otherwise final. Returns [messages] itself when the card has neither.
///
/// Depth counts messages from the end of the history, the current prompt
/// included: 0 follows the prompt, 1 precedes it. A depth beyond the history
/// lands right before its first message, never among the leading definitions.
List<ChatMessage> applyCharacterInjections({
  required CharacterCard character,
  required List<ChatMessage> messages,
}) {
  final note = character.depthPrompt;
  final noteText = note == null ? '' : _expand(note.prompt, character).trim();
  final closing = _expand(
    character.postHistoryInstructions,
    character,
  ).replaceAll(_originalMacro, '').trim();
  if (noteText.isEmpty && closing.isEmpty) return messages;
  final result = List<ChatMessage>.of(messages);
  if (note != null && noteText.isNotEmpty) {
    var historyStart = 0;
    while (historyStart < result.length &&
        result[historyStart].role == ChatMessageRole.system) {
      historyStart++;
    }
    result.insert(
      math.max(historyStart, result.length - note.depth),
      ChatMessage(
        role: switch (note.role) {
          CharacterPromptRole.system => ChatMessageRole.system,
          CharacterPromptRole.user => ChatMessageRole.user,
          CharacterPromptRole.assistant => ChatMessageRole.assistant,
        },
        content: noteText,
      ),
    );
  }
  if (closing.isNotEmpty) {
    result.add(ChatMessage(role: ChatMessageRole.system, content: closing));
  }
  return List.unmodifiable(result);
}

String _expand(String value, CharacterCard character) =>
    value.replaceAll('{{char}}', character.name);

/// Splits raw example dialogue on `<START>`; text without one is one block.
List<String> _exampleBlocks(String examples) => [
  for (final block in examples.split(_exampleSeparator))
    if (block.trim().isNotEmpty) block.trim(),
];
