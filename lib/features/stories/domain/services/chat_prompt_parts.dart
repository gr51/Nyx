// 提供编排请求用的零件：对话历史、示例拆分、角色卡替换与按深度插入。
import 'dart:math' as math;

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_message.dart';
import '../models/chat_session_note.dart';
import '../models/chat_turn.dart';

/// Where notes without an order of their own are sorted at a depth.
const defaultNoteOrder = 100;

final _exampleSeparator = RegExp('<START>', caseSensitive: false);

/// A prompt that goes between the messages of the conversation. [depth]
/// counts messages from the end, the current prompt included: 0 follows the
/// prompt, 1 precedes it. [text] is final and not empty.
typedef DepthNote = ({int depth, int order, PromptRole role, String text});

/// The conversation as sent: greeting, completed turns before [pending], and
/// the prompt being answered last. Unfinished replies are left out.
List<ChatMessage> buildChatHistory({
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
}) {
  final history = <ChatMessage>[
    if (opening.trim().isNotEmpty)
      ChatMessage(role: ChatMessageRole.assistant, content: opening),
  ];
  for (final turn in turns) {
    if (turn.id == pending.id) break;
    if (turn.status != ChatTurnStatus.complete) continue;
    if (turn.userVisibility.includedInHistory) {
      history.add(
        ChatMessage(role: ChatMessageRole.user, content: turn.userText),
      );
    }
    if (turn.assistantVisibility.includedInHistory) {
      history.add(
        ChatMessage(role: ChatMessageRole.assistant, content: turn.assistantText),
      );
    }
  }
  history.add(
    ChatMessage(role: ChatMessageRole.user, content: pending.userText),
  );
  return history;
}

/// Lets prompts quote the latest messages through `{{lastMessage}}` and its
/// per-speaker variants.
MacroContext withHistoryMacros(MacroContext macros, List<ChatMessage> history) {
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
List<String> exampleBlocks(String examples) => [
  for (final block in examples.split(_exampleSeparator))
    if (block.trim().isNotEmpty) block.trim(),
];

/// A card's own instruction in place of [original], which the card may quote
/// through `{{original}}`. A card that says nothing leaves [original] as it
/// is. Expanded and trimmed.
String cardInstruction(String cardText, String original, MacroContext context) {
  final replaced = expandMacros(
    cardText,
    context.withValues({MacroValue.original: original}),
  ).trim();
  return replaced.isEmpty ? expandMacros(original, context).trim() : replaced;
}

/// The notes a preset does not list: the card's own depth note, a persona
/// placed at a depth, then worldbook text for a depth. [lore] is final text;
/// the rest goes through [expand].
List<DepthNote> contextNotes({
  required CharacterCard character,
  required Persona? persona,
  ChatSessionNote sessionNote = const ChatSessionNote(),
  required ActivatedLore lore,
  required String Function(String text) expand,
}) {
  final cardNote = character.depthPrompt;
  return [
    if (cardNote != null)
      (
        depth: cardNote.depth,
        order: defaultNoteOrder,
        role: cardNote.role,
        text: expand(cardNote.prompt),
      ),
    if (sessionNote.enabled && sessionNote.valid && sessionNote.text.trim().isNotEmpty)
      (
        depth: sessionNote.depth,
        order: defaultNoteOrder + 1,
        role: sessionNote.role,
        text: expand(sessionNote.text),
      ),
    if (persona != null && persona.placement == PersonaPlacement.atDepth)
      (
        depth: persona.depth,
        order: defaultNoteOrder,
        role: persona.role,
        text: expand(persona.description),
      ),
    for (final block in lore.atDepth)
      (
        depth: block.depth,
        order: defaultNoteOrder,
        role: block.role,
        text: block.text.trim(),
      ),
  ].where((note) => note.text.isNotEmpty).toList();
}

/// Places [notes] into [history]. A depth beyond the history lands before its
/// first message. At one depth a higher order comes later; within an order
/// the roles follow as assistant, user, system, and notes sharing order and
/// role become one message. Returns [history] itself when there are no notes.
List<ChatMessage> injectAtDepth(
  List<ChatMessage> history,
  List<DepthNote> notes,
) {
  if (notes.isEmpty) return history;
  const roles = [PromptRole.assistant, PromptRole.user, PromptRole.system];
  final result = <ChatMessage>[];
  for (var index = 0; index <= history.length; index++) {
    final here = [
      for (final note in notes)
        if (math.max(0, history.length - note.depth) == index) note,
    ];
    final orders = {for (final note in here) note.order}.toList()..sort();
    for (final order in orders) {
      for (final role in roles) {
        final text = [
          for (final note in here)
            if (note.order == order && note.role == role) note.text,
        ].join('\n');
        if (text.isNotEmpty) {
          result.add(ChatMessage(role: messageRole(role), content: text));
        }
      }
    }
    if (index < history.length) result.add(history[index]);
  }
  return result;
}

ChatMessageRole messageRole(PromptRole role) => switch (role) {
  PromptRole.system => ChatMessageRole.system,
  PromptRole.user => ChatMessageRole.user,
  PromptRole.assistant => ChatMessageRole.assistant,
};
