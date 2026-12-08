// 按预设的条目顺序编排请求：填充角色、人设、世界书、示例与对话，并处理深度插入和系统消息合并。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/domain/services/prompt_macro_variable_resolver.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_order_projection.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_message.dart';
import '../models/chat_image_attachment.dart';
import '../models/chat_character_overrides.dart';
import '../models/chat_session_note.dart';
import '../models/chat_story_script.dart';
import 'chat_prompt_parts.dart';

/// Builds the request [preset] describes around [history], which always ends
/// in the current user prompt.
///
/// Prompts are sent in list order; a prompt with a depth goes between the
/// messages of the history instead, together with the card's depth note, a
/// persona placed at a depth and worldbook text meant for a depth. A prompt
/// that is switched off, or whose text turns out empty, sends nothing:
/// content that has no enabled prompt to carry it — a persona, worldbook
/// text, a card's instructions — stays out of the request.
///
/// [lore] keeps its worldbook slots, example blocks and depth notes. AN entries
/// wrap the session note; outlet entries only appear through a named macro.
List<ChatMessage> assemblePresetRequest({
  required Preset preset,
  required CharacterCard character,
  required List<ChatMessage> history,
  MacroContext? macros,
  Persona? persona,
  ChatSessionNote sessionNote = const ChatSessionNote(),
  ChatStoryScript storyScript = const ChatStoryScript.empty(),
  ChatCharacterOverrides characterOverrides = const ChatCharacterOverrides(),
  ActivatedLore lore = const ActivatedLore.none(),
  DepthNote? memoryNote,
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  Map<String, Object?>? templateVariables,
  MacroVariableResolver? variables,
  List<String>? examplesOverride,
  int? exampleBlockLimit,
  void Function(int count)? onExampleBlockCount,
}) {
  final prepared = preparePresetRequest(
    preset: preset,
    character: character,
    history: history,
    macros: macros,
    persona: persona,
    sessionNote: sessionNote,
    storyScript: storyScript,
    characterOverrides: characterOverrides,
    lore: lore,
    memoryNote: memoryNote,
    extraNotes: extraNotes,
    extraSystemText: extraSystemText,
    templateVariables: templateVariables,
    variables: variables,
    examplesOverride: examplesOverride,
    includeExampleHeading: exampleBlockLimit == null || exampleBlockLimit > 0,
  );
  onExampleBlockCount?.call(prepared.exampleBlockCount);
  return prepared.layout(history, exampleBlockLimit);
}

/// Fully evaluates one request against its unpruned logical history. Budget
/// candidates only replace transmitted history/example blocks; macro values,
/// random choices, and temporary variable writes remain frozen across them.
PreparedPresetRequest preparePresetRequest({
  required Preset preset,
  required CharacterCard character,
  required List<ChatMessage> history,
  MacroContext? macros,
  Persona? persona,
  ChatSessionNote sessionNote = const ChatSessionNote(),
  ChatStoryScript storyScript = const ChatStoryScript.empty(),
  ChatCharacterOverrides characterOverrides = const ChatCharacterOverrides(),
  ActivatedLore lore = const ActivatedLore.none(),
  DepthNote? memoryNote,
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  Map<String, Object?>? templateVariables,
  MacroVariableResolver? variables,
  List<String>? examplesOverride,
  bool includeExampleHeading = true,
}) {
  final context = macros == null ? null : withHistoryMacros(macros, history);
  final outlets = lore.outletValues;
  // 每个装配变体持有独立覆盖层；候选布局不重复求值或写入持久化存储。
  final promptVariables = PromptMacroVariableResolver(variables);
  String expand(String text) => context == null
      ? text
      : expandMacros(
          text,
          context,
          outlets: outlets,
          templateVariables: templateVariables,
          variables: promptVariables,
        ).trim();
  final prompts = presetRequestPrompts(
    preset,
    ownerId: character.id,
  ).where((prompt) => prompt.enabled).toList();

  String instruction(PresetPrompt prompt, String cardText) {
    final selectedCardText = prompt.cardOverride ? cardText : '';
    if (context == null) {
      return selectedCardText.trim().isEmpty ? prompt.content : selectedCardText;
    }
    return cardInstruction(
      selectedCardText,
      prompt.content,
      context,
      outlets: outlets,
      templateVariables: templateVariables,
      variables: promptVariables,
    );
  }

  String textOf(PresetPrompt prompt) => switch (prompt.slot) {
    null => expand(prompt.content),
    PresetSlot.main => instruction(prompt, character.systemPrompt),
    PresetSlot.postHistory => instruction(
      prompt,
      character.postHistoryInstructions,
    ),
    PresetSlot.loreBefore => lore.before.join('\n').trim(),
    PresetSlot.loreAfter => lore.after.join('\n').trim(),
    PresetSlot.persona =>
      persona != null && persona.placement == PersonaPlacement.inPrompt
          ? expand(persona.description)
          : '',
    PresetSlot.description => expand(
      characterOverrides.description ?? character.description,
    ),
    PresetSlot.personality => expand(
      characterOverrides.personality ?? character.personality,
    ),
    PresetSlot.scenario => expand(
      characterOverrides.scenario ?? character.scenario,
    ),
    PresetSlot.examples || PresetSlot.history => '',
  };

  final notes = <DepthNote>[];
  final before = <_Part>[];
  final after = <_Part>[];
  final exampleParts = <_Part>[];
  var examplePosition = -1;
  var exampleBeforeHistory = false;
  var exampleBlockCount = 0;
  var newChat = '';
  var parts = before;
  for (final prompt in prompts) {
    switch (prompt.slot) {
      case PresetSlot.history:
        newChat = expand(preset.newChatPrompt);
        parts = after;
      case PresetSlot.examples:
        examplePosition = parts.length;
        exampleBeforeHistory = identical(parts, before);
        final blocks =
            examplesOverride ??
            [
              ...lore.examplesTop.expand(exampleBlocks),
              ...exampleBlocks(expand(character.messageExample)),
              ...lore.examplesBottom.expand(exampleBlocks),
            ];
        exampleBlockCount = blocks.length;
        if (blocks.isNotEmpty && includeExampleHeading) {
          final heading = expand(preset.newExampleChatPrompt);
          for (final block in blocks) {
            exampleParts.add((
              role: messageRole(prompt.role),
              text: heading.isEmpty ? block : '$heading\n$block',
              joins: false,
              images: const [],
            ));
          }
        }
      default:
        final text = textOf(prompt);
        if (text.isEmpty) continue;
        if (prompt.depth case final depth?) {
          notes.add((
            depth: depth,
            order: prompt.order,
            role: prompt.role,
            text: text,
          ));
        } else {
          parts.add((
            role: messageRole(prompt.role),
            text: text,
            joins: true,
            images: const [],
          ));
        }
    }
  }
  notes.addAll(
    contextNotes(
      character: character,
      persona: persona,
      sessionNote: sessionNote,
      storyScript: storyScript,
      lore: lore,
      expand: expand,
      memoryNote: memoryNote,
      extraNotes: extraNotes,
    ),
  );

  return (
    exampleBlockCount: exampleBlockCount,
    layout: (List<ChatMessage> candidateHistory, [int? keepExamples]) {
      final selectedExamples = keepExamples == null
          ? exampleParts
          : exampleParts.take(keepExamples < 0 ? 0 : keepExamples).toList();
      final leading = <_Part>[...before];
      final trailing = <_Part>[...after];
      if (examplePosition >= 0) {
        final destination = exampleBeforeHistory ? leading : trailing;
        destination.insertAll(examplePosition, selectedExamples);
      }
      final sequence = <_Part>[
        ...leading,
        // 外部贡献已经完成格式化，不能再次执行宏或模板。
        if (extraSystemText != null && extraSystemText.trim().isNotEmpty)
          (
            role: ChatMessageRole.system,
            text: extraSystemText,
            joins: true,
            images: const [],
          ),
        if (newChat.isNotEmpty)
          (
            role: ChatMessageRole.system,
            text: newChat,
            joins: false,
            images: const [],
          ),
        for (final message in injectAtDepth(candidateHistory, notes))
          (
            role: message.role,
            text: message.content,
            joins: true,
            images: message.images,
          ),
        ...trailing,
      ];
      return List.unmodifiable(
        preset.squashSystemMessages
            ? _squashed(sequence)
            : sequence.map(_message),
      );
    },
  );
}

typedef PreparedPresetRequest = ({
  int exampleBlockCount,
  List<ChatMessage> Function(List<ChatMessage>, [int?]) layout,
});

/// Joins neighbouring system messages with a line break.
Iterable<ChatMessage> _squashed(List<_Part> parts) sync* {
  StringBuffer? pending;
  for (final part in parts) {
    if (part.role == ChatMessageRole.system &&
        part.joins &&
        part.images.isEmpty) {
      if (pending == null) {
        pending = StringBuffer(part.text);
      } else {
        pending
          ..write('\n')
          ..write(part.text);
      }
      continue;
    }
    if (pending != null) {
      yield ChatMessage(
        role: ChatMessageRole.system,
        content: pending.toString(),
      );
      pending = null;
    }
    yield _message(part);
  }
  if (pending != null) {
    yield ChatMessage(
      role: ChatMessageRole.system,
      content: pending.toString(),
    );
  }
}

ChatMessage _message(_Part part) =>
    ChatMessage(role: part.role, content: part.text, images: part.images);

/// A message to send. [joins] tells whether squashing may merge it with a
/// neighbouring system message.
typedef _Part = ({
  ChatMessageRole role,
  String text,
  bool joins,
  List<ChatImageAttachment> images,
});
