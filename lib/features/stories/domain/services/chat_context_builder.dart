// 从角色快照、人设、开场白与当前会话的完整回合构建生成上下文，排除未完成回复。
import 'dart:math' as math;

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_message.dart';
import '../models/chat_turn.dart';

const _defaultInstruction = '请扮演以下角色，与用户进行对话。不要替用户决定行动或编写用户的回复。';
const _exampleHeading = '[示例对话]';
const _newChatHeading = '[开始新的对话]';
final _exampleSeparator = RegExp('<START>', caseSensitive: false);

/// Builds the part of a request that resources may still extend: character
/// definition, example dialogue, greeting, completed history and the prompt.
///
/// [opening] is sent as given. Card fields are expanded with [macros], which
/// defaults to the character's own macros without a persona. [persona] adds
/// the user's description to the definition when it is placed in the prompt.
/// The result always ends in the current user prompt. Notes that belong inside
/// or after the history are added later by [applyPromptInjections].
List<ChatMessage> buildChatContext({
  required CharacterCard character,
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
  MacroContext? macros,
  Persona? persona,
}) {
  final history = <ChatMessage>[
    if (opening.trim().isNotEmpty)
      ChatMessage(role: ChatMessageRole.assistant, content: opening),
  ];
  for (final turn in turns) {
    if (turn.id == pending.id) break;
    if (turn.status != ChatTurnStatus.complete) continue;
    history.add(
      ChatMessage(role: ChatMessageRole.user, content: turn.userText),
    );
    history.add(
      ChatMessage(role: ChatMessageRole.assistant, content: turn.assistantText),
    );
  }
  history.add(
    ChatMessage(role: ChatMessageRole.user, content: pending.userText),
  );

  final context = _withHistory(macros ?? characterMacros(character), history);
  String expand(String value) => expandMacros(value, context);
  // A card may bring its own main instruction and wrap ours via {{original}}.
  final cardInstruction = expandMacros(
    character.systemPrompt,
    context.withValues(const {MacroValue.original: _defaultInstruction}),
  ).trim();
  final definition = [
    cardInstruction.isEmpty ? _defaultInstruction : cardInstruction,
    '角色：${character.name}',
    for (final (label, value) in [
      ('描述', expand(character.description)),
      ('人格', expand(character.personality)),
      ('场景', expand(character.scenario)),
      if (persona != null && persona.placement == PersonaPlacement.inPrompt)
        ('用户（${persona.name}）', expand(persona.description)),
    ])
      if (value.trim().isNotEmpty) '$label：$value',
  ].join('\n\n');
  final examples = _exampleBlocks(expand(character.messageExample));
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

/// Adds the notes that sit inside or after the history to a request that is
/// otherwise final: a persona placed at a depth, the card's depth note and its
/// post-history instructions. Returns [messages] itself when there are none.
///
/// Depth counts messages from the end of the history, the current prompt
/// included: 0 follows the prompt, 1 precedes it. A depth beyond the history
/// lands right before its first message, never among the leading definitions.
/// At the same depth the persona comes before the card's note.
List<ChatMessage> applyPromptInjections({
  required CharacterCard character,
  required List<ChatMessage> messages,
  MacroContext? macros,
  Persona? persona,
}) {
  final cardNote = character.depthPrompt;
  final personaNote =
      persona != null && persona.placement == PersonaPlacement.atDepth
      ? persona
      : null;
  final closingTemplate = character.postHistoryInstructions;
  if (cardNote == null &&
      personaNote == null &&
      closingTemplate.trim().isEmpty) {
    return messages;
  }
  var historyStart = 0;
  while (historyStart < messages.length &&
      messages[historyStart].role == ChatMessageRole.system) {
    historyStart++;
  }
  final context = _withHistory(
    macros ?? characterMacros(character),
    messages.sublist(historyStart),
  );
  String expand(String value) => expandMacros(value, context).trim();
  final notes = [
    if (personaNote != null)
      (personaNote.depth, personaNote.role, expand(personaNote.description)),
    if (cardNote != null)
      (cardNote.depth, cardNote.role, expand(cardNote.prompt)),
  ].where((note) => note.$3.isNotEmpty).toList();
  // There is no built-in closing instruction for {{original}} to stand for.
  final closing = expand(closingTemplate);
  if (notes.isEmpty && closing.isEmpty) return messages;

  final result = <ChatMessage>[];
  for (var index = 0; index <= messages.length; index++) {
    for (final (depth, role, text) in notes) {
      if (math.max(historyStart, messages.length - depth) == index) {
        result.add(ChatMessage(role: _messageRole(role), content: text));
      }
    }
    if (index < messages.length) result.add(messages[index]);
  }
  if (closing.isNotEmpty) {
    result.add(ChatMessage(role: ChatMessageRole.system, content: closing));
  }
  return List.unmodifiable(result);
}

ChatMessageRole _messageRole(PromptRole role) => switch (role) {
  PromptRole.system => ChatMessageRole.system,
  PromptRole.user => ChatMessageRole.user,
  PromptRole.assistant => ChatMessageRole.assistant,
};

/// Lets prompts quote the latest messages through `{{lastMessage}}` and its
/// per-speaker variants.
MacroContext _withHistory(MacroContext macros, List<ChatMessage> history) {
  String last(bool Function(ChatMessage message) matches) {
    for (final message in history.reversed) {
      if (matches(message)) return message.content;
    }
    return '';
  }

  return macros.withValues({
    MacroValue.lastMessage: last((_) => true),
    MacroValue.lastUserMessage: last(
      (message) => message.role == ChatMessageRole.user,
    ),
    MacroValue.lastCharMessage: last(
      (message) => message.role == ChatMessageRole.assistant,
    ),
  });
}

/// Splits raw example dialogue on `<START>`; text without one is one block.
List<String> _exampleBlocks(String examples) => [
  for (final block in examples.split(_exampleSeparator))
    if (block.trim().isNotEmpty) block.trim(),
];
