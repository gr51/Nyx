// 未选用预设时的内置编排：角色定义合为一条系统消息，其后是示例、对话与深度提示。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_message.dart';
import 'chat_prompt_parts.dart';

const _defaultInstruction = '请扮演以下角色，与用户进行对话。不要替用户决定行动或编写用户的回复。';
const _exampleHeading = '[示例对话]';
const _newChatHeading = '[开始新的对话]';

/// Builds the request used while no preset is in effect: character
/// definition, example dialogue, then [history], which always ends in the
/// current user prompt.
///
/// Card fields are expanded with [macros], which defaults to the character's
/// own macros without a persona. [persona] adds the user's description to the
/// definition when it is placed in the prompt, and [lore] follows it. Notes
/// that belong inside or after the history are added by
/// [applyPromptInjections].
List<ChatMessage> buildChatContext({
  required CharacterCard character,
  required List<ChatMessage> history,
  MacroContext? macros,
  Persona? persona,
  List<String> lore = const [],
}) {
  final context = withHistoryMacros(
    macros ?? characterMacros(character),
    history,
  );
  String expand(String value) => expandMacros(value, context);
  final definition = [
    // A card may bring its own main instruction and wrap ours via {{original}}.
    cardInstruction(character.systemPrompt, _defaultInstruction, context),
    '角色：${character.name}',
    for (final (label, value) in [
      ('描述', expand(character.description)),
      ('人格', expand(character.personality)),
      ('场景', expand(character.scenario)),
      if (persona != null && persona.placement == PersonaPlacement.inPrompt)
        ('用户（${persona.name}）', expand(persona.description)),
    ])
      if (value.trim().isNotEmpty) '$label：$value',
    ...lore,
  ].join('\n\n');
  final examples = exampleBlocks(expand(character.messageExample));
  return List.unmodifiable([
    ChatMessage(role: ChatMessageRole.system, content: definition),
    if (examples.isNotEmpty) ...[
      ChatMessage(
        role: ChatMessageRole.system,
        content: [for (final block in examples) '$_exampleHeading\n$block']
            .join('\n\n'),
      ),
      // Marks where the samples end, so they are not read as real history.
      const ChatMessage(role: ChatMessageRole.system, content: _newChatHeading),
    ],
    ...history,
  ]);
}

/// Adds the notes that sit inside or after the history to a request built by
/// [buildChatContext]: a persona placed at a depth, the card's depth note and
/// its post-history instructions. Returns [messages] itself when there are
/// none.
///
/// Depth counts messages from the end of the history, the current prompt
/// included: 0 follows the prompt, 1 precedes it. A depth beyond the history
/// lands right before its first message, never among the leading definitions.
/// Notes at one depth are ordered as [injectAtDepth] describes.
List<ChatMessage> applyPromptInjections({
  required CharacterCard character,
  required List<ChatMessage> messages,
  MacroContext? macros,
  Persona? persona,
}) {
  final persistent = persona?.placement == PersonaPlacement.atDepth;
  if (character.depthPrompt == null &&
      !persistent &&
      character.postHistoryInstructions.trim().isEmpty) {
    return messages;
  }
  var historyStart = 0;
  while (historyStart < messages.length &&
      messages[historyStart].role == ChatMessageRole.system) {
    historyStart++;
  }
  final history = messages.sublist(historyStart);
  final context = withHistoryMacros(
    macros ?? characterMacros(character),
    history,
  );
  final notes = cardAndPersonaNotes(
    character: character,
    persona: persona,
    expand: (text) => expandMacros(text, context).trim(),
  );
  // There is no built-in closing instruction for {{original}} to stand for.
  final closing = cardInstruction(
    character.postHistoryInstructions,
    '',
    context,
  );
  if (notes.isEmpty && closing.isEmpty) return messages;
  return List.unmodifiable([
    ...messages.take(historyStart),
    ...injectAtDepth(history, notes),
    if (closing.isNotEmpty)
      ChatMessage(role: ChatMessageRole.system, content: closing),
  ]);
}
