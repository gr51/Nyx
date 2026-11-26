// 按上下文词元和传输字节预算装配预设请求，依次裁剪示例对话和较早历史，保留核心提示与当前消息。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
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

  // Fast path: try the full unpruned request first.
  final full = assemblePresetRequest(
    preset: preset,
    character: character,
    history: history,
    macros: macros,
    persona: persona,
    sessionNote: sessionNote,
    characterOverrides: characterOverrides,
    lore: lore,
  );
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
  String expand(String text) => expandMacros(text, context, outlets: outlets).trim();
  final totalExamples = [
    ...lore.examplesTop.expand(exampleBlocks),
    ...exampleBlocks(expand(character.messageExample)),
    ...lore.examplesBottom.expand(exampleBlocks),
  ].length;

  List<ChatMessage> buildWith({
    required int keepExamples,
    required int dropHistory,
  }) {
    final trimmedHistory = dropHistory <= 0
        ? history
        : history.sublist(dropHistory.clamp(0, history.length));
    if (keepExamples >= totalExamples) {
      return assemblePresetRequest(
        preset: preset,
        character: character,
        history: trimmedHistory,
        macros: macros,
        persona: persona,
        sessionNote: sessionNote,
        characterOverrides: characterOverrides,
        lore: lore,
      );
    }
    // Trim example dialogue blocks cleanly without mutating the character card.
    final trimmedLore = ActivatedLore(
      before: lore.before,
      after: lore.after,
      beforeAuthorNote: lore.beforeAuthorNote,
      afterAuthorNote: lore.afterAuthorNote,
      outlets: lore.outlets,
      atDepth: lore.atDepth,
      examplesTop: const [],
      examplesBottom: const [],
    );
    final allBlocks = [
      ...lore.examplesTop.expand(exampleBlocks),
      ...exampleBlocks(expand(character.messageExample)),
      ...lore.examplesBottom.expand(exampleBlocks),
    ];
    final keptExamplesText = keepExamples <= 0
        ? ''
        : allBlocks.take(keepExamples).join('\n<START>\n');
    final adjustedCard = CharacterCard(
      id: character.id,
      name: character.name,
      description: character.description,
      personality: character.personality,
      scenario: character.scenario,
      openingMessage: character.openingMessage,
      tags: character.tags,
      format: character.format,
      source: character.source,
      hasLorebook: character.hasLorebook,
      portraitPath: character.portraitPath,
      systemPrompt: character.systemPrompt,
      postHistoryInstructions: character.postHistoryInstructions,
      messageExample: keptExamplesText,
      alternateGreetings: character.alternateGreetings,
      depthPrompt: character.depthPrompt,
    );
    return assemblePresetRequest(
      preset: preset,
      character: adjustedCard,
      history: trimmedHistory,
      macros: macros,
      persona: persona,
      sessionNote: sessionNote,
      characterOverrides: characterOverrides,
      lore: trimmedLore,
    );
  }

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
