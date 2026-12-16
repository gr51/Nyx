// 组装对话历史、示例、角色指令和会话备注，将世界书作者注释条目固定在备注两侧。
import 'dart:math' as math;

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/domain/services/template_evaluator.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_message.dart';
import '../models/chat_image_attachment.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_session_note.dart';
import '../models/chat_story_script.dart';
import '../models/chat_turn.dart';
import 'reply_variable_projection.dart';

/// Where notes without an order of their own are sorted at a depth.
const defaultNoteOrder = 100;

final _exampleSeparator = RegExp('<START>', caseSensitive: false);

/// A prompt that goes between the messages of the conversation. [depth]
/// counts messages from the end, the current prompt included: 0 follows the
/// prompt, 1 precedes it. [text] is final and not empty.
typedef DepthNote = ({int depth, int order, PromptRole role, String text});

/// 规范流按存储顺序保留独立 system/旁白行；旧调用方可继续提供 turns。
/// 目标回合之前只纳入完整回复，隐藏/删除不发送，助手正文交给启用的插件剥离指令块。
List<ChatMessage> buildChatHistory({
  required String opening,
  required List<ChatTurn> turns,
  required ChatTurn pending,
  ChatMessageStream? messageStream,
  String? sessionId,
}) {
  if (messageStream != null) {
    final target = messageStream.turnLinks
        .where((link) => link.state.id == pending.id)
        .firstOrNull;
    final stop = target == null
        ? messageStream.messages.length
        : messageStream.indexOfId(target.firstMessageId);
    final unfinished = <String>{
      for (final link in messageStream.turnLinks)
        if (link.state.status != ChatTurnStatus.complete) ...[
          ?link.userMessageId,
          link.assistantMessageId,
        ],
    };
    final history = <ChatMessage>[];
    for (final record in messageStream.messages.take(stop)) {
      if (record.hidden || unfinished.contains(record.id)) continue;
      final content = record.id == messageStream.openingMessageId
          ? opening
          : record.role == ChatMessageRole.assistant
          ? ReplyVariableProjection.stripDirectives(
              record.mes,
              sessionId: sessionId,
            )
          : record.mes;
      final images = ChatImageAttachment.fromExtra(record.extra);
      if (content.isNotEmpty || images.isNotEmpty) {
        history.add(
          ChatMessage(role: record.role, content: content, images: images),
        );
      }
    }
    final userRecord = target?.userMessageId == null
        ? null
        : messageStream.messages
              .where((m) => m.id == target!.userMessageId)
              .firstOrNull;
    history.add(
      ChatMessage(
        role: ChatMessageRole.user,
        content: pending.userText,
        images: userRecord == null
            ? const []
            : ChatImageAttachment.fromExtra(userRecord.extra),
      ),
    );
    return history;
  }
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
      final text = ReplyVariableProjection.stripDirectives(
        turn.assistantText,
        sessionId: sessionId,
      );
      if (text.isNotEmpty) {
        history.add(
          ChatMessage(role: ChatMessageRole.assistant, content: text),
        );
      }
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
String cardInstruction(
  String cardText,
  String original,
  MacroContext context, {
  Map<String, String>? outlets,
  Map<String, Object?>? templateVariables,
  MacroVariableResolver? variables,
}) {
  String expand(String text, MacroContext macros, {bool evaluate = true}) =>
      expandMacros(
        text,
        macros,
        outlets: outlets,
        variables: variables,
        templateVariables: evaluate ? templateVariables : null,
      ).trim();
  final prepared = templateVariables != null && original.contains('<%')
      ? const TemplateEvaluator().evaluate(original, templateVariables)
      : original;
  final replaced = expand(
    cardText,
    context.withValues({MacroValue.original: prepared}),
  );
  return replaced.isEmpty
      ? expand(prepared, context, evaluate: false)
      : replaced;
}

/// The card's depth note, session author's note, depth persona and depth lore.
/// AN lore wraps the session note as one message, with its depth and role;
/// disabling the note suppresses the entire block. An enabled empty note can
/// still anchor lore. [lore] is final text; only the other fields are expanded.
List<DepthNote> contextNotes({
  required CharacterCard character,
  required Persona? persona,
  ChatSessionNote sessionNote = const ChatSessionNote(),
  ChatStoryScript storyScript = const ChatStoryScript.empty(),
  required ActivatedLore lore,
  required String Function(String text) expand,
  DepthNote? memoryNote,
  List<DepthNote> extraNotes = const [],
}) {
  final cardNote = character.depthPrompt;
  final storyScriptText = storyScript.isActive
      ? storyScript.buildPromptText(expand: expand)
      : null;
  return [
    if (cardNote != null)
      (
        depth: cardNote.depth,
        order: defaultNoteOrder,
        role: cardNote.role,
        text: expand(cardNote.prompt),
      ),
    if (memoryNote != null && memoryNote.text.trim().isNotEmpty) memoryNote,
    if (sessionNote.enabled && sessionNote.valid)
      (
        depth: sessionNote.depth,
        order: defaultNoteOrder + 1,
        role: sessionNote.role,
        text: [
          ...lore.beforeAuthorNote,
          expand(sessionNote.text),
          ...lore.afterAuthorNote,
        ].where((text) => text.trim().isNotEmpty).join('\n'),
      ),
    if (storyScriptText != null && storyScriptText.isNotEmpty)
      (
        depth: storyScript.depth,
        order: defaultNoteOrder + 2,
        role: storyScript.role,
        text: storyScriptText,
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
    // 表格和规则提供最终文本，沿用深度、顺序与角色，不再展开模板。
    ...extraNotes,
  ].where((note) => note.text.trim().isNotEmpty).toList();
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
