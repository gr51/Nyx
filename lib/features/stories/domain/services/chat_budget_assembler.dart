// 按上下文词元和传输字节预算装配预设请求，依次裁剪示例对话和较早历史，保留核心提示与当前消息。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_character_overrides.dart';
import '../models/chat_message.dart';
import '../models/chat_request_budget.dart';
import '../models/chat_session_note.dart';
import 'chat_preset_assembler.dart';
import 'chat_prompt_parts.dart';
import 'chat_request_byte_estimator.dart';

/// Assembles a preset request under [budget].
///
/// When both [ChatRequestBudget.promptTokens] and [ChatRequestBudget.maxRequestBytes]
/// are null, returns the unpruned request with estimated token statistics.
/// Otherwise drops example dialogue blocks from the back first, then older
/// history messages from the front, always keeping the current trailing prompt
/// and mandatory preset/depth instructions. If even the mandatory request
/// cannot fit, throws [ChatRequestBudgetExceeded] when [throwOnExceeded] is
/// true, or marks [ChatAssembledRequest.budgetExceeded] for read-only previews.
ChatAssembledRequest assembleBudgetedPresetRequest({
  required Preset preset,
  required CharacterCard character,
  required List<ChatMessage> history,
  required ChatRequestBudget budget,
  MacroContext? macros,
  Persona? persona,
  ChatSessionNote sessionNote = const ChatSessionNote(),
  ChatCharacterOverrides characterOverrides = const ChatCharacterOverrides(),
  ActivatedLore lore = const ActivatedLore.none(),
  DepthNote? memoryNote,
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  Map<String, Object?>? templateVariables,
  MacroVariableResolver? variables,
  List<ChatMessage> trailing = const [],
  bool throwOnExceeded = true,
}) {
  final promptTokenLimit = budget.promptTokens;
  final byteLimit = budget.maxRequestBytes;
  final hasTokenLimit = promptTokenLimit != null;
  final hasByteLimit = byteLimit != null;

  bool fits(List<ChatMessage> messages, int tokens) {
    if (hasTokenLimit && tokens > promptTokenLimit) return false;
    if (hasByteLimit && estimateChatRequestBytes(messages) > byteLimit) {
      return false;
    }
    return true;
  }

  List<ChatMessage> build(List<ChatMessage> slice, {List<String>? examples}) {
    final assembled = assemblePresetRequest(
      preset: preset,
      character: character,
      history: slice,
      macros: macros,
      persona: persona,
      sessionNote: sessionNote,
      characterOverrides: characterOverrides,
      lore: lore,
      memoryNote: memoryNote,
      extraNotes: extraNotes,
      extraSystemText: extraSystemText,
      templateVariables: templateVariables,
      variables: variables,
      examplesOverride: examples,
    );
    return trailing.isEmpty ? assembled : [...assembled, ...trailing];
  }

  // Fast path: try the full unpruned request first.
  final full = build(history);
  final fullTokens = estimateRequestTokens(full.map((m) => m.content));
  if ((!hasTokenLimit && !hasByteLimit) || fits(full, fullTokens)) {
    return ChatAssembledRequest(
      messages: full,
      estimatedTokens: fullTokens,
      keptHistoryMessages: history.length,
      droppedHistoryMessages: 0,
      droppedExampleBlocks: 0,
      contextTokens: budget.contextTokens,
    );
  }

  // Count how many example blocks exist so we can drop them from oldest/last
  // before touching real conversation history.
  final context = withHistoryMacros(
    macros ?? characterMacros(character),
    history,
  );
  final outlets = lore.outletValues;
  final expandedExamples = expandMacros(
    character.messageExample,
    context,
    outlets: outlets,
    templateVariables: templateVariables,
    variables: variables,
  );
  final examples = [
    ...lore.examplesTop.expand(exampleBlocks),
    ...exampleBlocks(expandedExamples),
    ...lore.examplesBottom.expand(exampleBlocks),
  ];
  final totalExamples = examples.length;

  List<ChatMessage> buildWith({
    required int keepExamples,
    required int dropHistory,
  }) => build(
    dropHistory <= 0 ? history : history.sublist(dropHistory),
    // Do not feed already expanded example text back through EJS.
    examples: examples.take(keepExamples).toList(growable: false),
  );

  // Stage 1: prune example blocks while keeping full history.
  if (totalExamples > 0) {
    for (var keep = totalExamples - 1; keep >= 0; keep--) {
      final candidate = buildWith(keepExamples: keep, dropHistory: 0);
      final tokens = estimateRequestTokens(candidate.map((m) => m.content));
      if (fits(candidate, tokens)) {
        return ChatAssembledRequest(
          messages: candidate,
          estimatedTokens: tokens,
          keptHistoryMessages: history.length,
          droppedHistoryMessages: 0,
          droppedExampleBlocks: totalExamples - keep,
          contextTokens: budget.contextTokens,
        );
      }
    }
  }

  // Stage 2: binary-search the minimum number of leading history messages to
  // drop while always keeping the final message (the current user prompt).
  final maxDroppable = history.length > 1 ? history.length - 1 : 0;
  if (maxDroppable > 0) {
    final minimal = buildWith(keepExamples: 0, dropHistory: maxDroppable);
    final minimalTokens = estimateRequestTokens(minimal.map((m) => m.content));
    if (fits(minimal, minimalTokens)) {
      var low = 1;
      var high = maxDroppable;
      var bestDrop = maxDroppable;
      var bestMessages = minimal;
      var bestTokens = minimalTokens;
      while (low <= high) {
        final mid = (low + high) >> 1;
        final candidate = buildWith(keepExamples: 0, dropHistory: mid);
        final tokens = estimateRequestTokens(candidate.map((m) => m.content));
        if (fits(candidate, tokens)) {
          bestDrop = mid;
          bestMessages = candidate;
          bestTokens = tokens;
          high = mid - 1;
        } else {
          low = mid + 1;
        }
      }
      return ChatAssembledRequest(
        messages: bestMessages,
        estimatedTokens: bestTokens,
        keptHistoryMessages: history.length - bestDrop,
        droppedHistoryMessages: bestDrop,
        droppedExampleBlocks: totalExamples,
        contextTokens: budget.contextTokens,
      );
    }
    final exceeded = ChatAssembledRequest(
      messages: minimal,
      estimatedTokens: minimalTokens,
      keptHistoryMessages: history.length - maxDroppable,
      droppedHistoryMessages: maxDroppable,
      droppedExampleBlocks: totalExamples,
      contextTokens: budget.contextTokens,
      budgetExceeded: true,
    );
    if (throwOnExceeded) {
      throw ChatRequestBudgetExceeded(exceeded);
    }
    return exceeded;
  }

  final minimal = totalExamples > 0
      ? buildWith(keepExamples: 0, dropHistory: 0)
      : full;
  final minimalTokens = estimateRequestTokens(minimal.map((m) => m.content));
  final exceeded = ChatAssembledRequest(
    messages: minimal,
    estimatedTokens: minimalTokens,
    keptHistoryMessages: history.length,
    droppedHistoryMessages: 0,
    droppedExampleBlocks: totalExamples,
    contextTokens: budget.contextTokens,
    budgetExceeded: true,
  );
  if (throwOnExceeded) {
    throw ChatRequestBudgetExceeded(exceeded);
  }
  return exceeded;
}
