// 按上下文词元和传输字节预算装配预设请求，依次裁剪示例对话和较早历史，保留核心提示与当前消息。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../models/chat_character_overrides.dart';
import '../models/chat_message.dart';
import '../models/chat_request_budget.dart';
import '../models/chat_session_note.dart';
import '../models/chat_story_script.dart';
import 'chat_preset_assembler.dart';
import 'chat_image_token_estimator.dart';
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
  ChatStoryScript storyScript = const ChatStoryScript.empty(),
  ChatCharacterOverrides characterOverrides = const ChatCharacterOverrides(),
  ActivatedLore lore = const ActivatedLore.none(),
  DepthNote? memoryNote,
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  Map<String, Object?>? templateVariables,
  MacroVariableResolver? variables,
  List<ChatMessage> trailing = const [],
  bool throwOnExceeded = true,
  TextTokenCounter counter = const EstimatedTextTokenCounter(),
  String imageModelId = '',
}) {
  final promptTokenLimit = budget.promptTokens;
  final byteLimit = budget.maxRequestBytes;
  final hasTokenLimit = promptTokenLimit != null;
  final hasByteLimit = byteLimit != null;

  RequestTokenCount count(List<ChatMessage> messages) => countChatMessageTokens(
    messages,
    imageModelId: imageModelId,
    counter: counter,
  );

  bool fits(List<ChatMessage> messages, int tokens) {
    if (hasTokenLimit && tokens > promptTokenLimit) return false;
    if (hasByteLimit && estimateChatRequestBytes(messages) > byteLimit) {
      return false;
    }
    return true;
  }

  // 对完整逻辑历史求值一次；候选布局只删传输消息，不重新抽随机值或执行宏。
  PreparedPresetRequest prepare({bool includeExampleHeading = true}) =>
      preparePresetRequest(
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
        includeExampleHeading: includeExampleHeading,
      );
  final prepared = prepare();
  final totalExamples = prepared.exampleBlockCount;
  PreparedPresetRequest? withoutExampleHeading;
  List<ChatMessage> build(List<ChatMessage> slice, {int? keepExamples}) {
    // 零示例是独立语义变体：不执行不会发送的标题，之后仍只做冻结布局。
    final source = keepExamples == 0 && totalExamples > 0
        ? (withoutExampleHeading ??= prepare(includeExampleHeading: false))
        : prepared;
    final assembled = source.layout(slice, keepExamples);
    return trailing.isEmpty ? assembled : [...assembled, ...trailing];
  }

  // Fast path: try the full unpruned request first.
  final full = build(history);
  final fullTokens = count(full);
  if ((!hasTokenLimit && !hasByteLimit) || fits(full, fullTokens.total.value)) {
    return ChatAssembledRequest(
      messages: full,
      estimatedTokens: fullTokens.total.value,
      contentTokens: fullTokens.content.value,
      contentTokensExact: fullTokens.content.isExact,
      keptHistoryMessages: history.length,
      droppedHistoryMessages: 0,
      droppedExampleBlocks: 0,
      contextTokens: budget.contextTokens,
    );
  }

  // 示例数量来自完整装配的实际槽位；候选请求仍按预设顺序重新求值。
  // 不在只读基线提前展开示例，以免丢失前置 setvar/addvar 的临时值。
  List<ChatMessage> buildWith({
    required int keepExamples,
    required int dropHistory,
  }) => build(
    dropHistory <= 0 ? history : history.sublist(dropHistory),
    keepExamples: keepExamples,
  );

  // Stage 1: prune example blocks while keeping full history.
  if (totalExamples > 0) {
    for (var keep = totalExamples - 1; keep >= 0; keep--) {
      final candidate = buildWith(keepExamples: keep, dropHistory: 0);
      final tokens = count(candidate);
      if (fits(candidate, tokens.total.value)) {
        return ChatAssembledRequest(
          messages: candidate,
          estimatedTokens: tokens.total.value,
          contentTokens: tokens.content.value,
          contentTokensExact: tokens.content.isExact,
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
    final minimalTokens = count(minimal);
    if (fits(minimal, minimalTokens.total.value)) {
      var low = 1;
      var high = maxDroppable;
      var bestDrop = maxDroppable;
      var bestMessages = minimal;
      var bestTokens = minimalTokens;
      while (low <= high) {
        final mid = (low + high) >> 1;
        final candidate = buildWith(keepExamples: 0, dropHistory: mid);
        final tokens = count(candidate);
        if (fits(candidate, tokens.total.value)) {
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
        estimatedTokens: bestTokens.total.value,
        contentTokens: bestTokens.content.value,
        contentTokensExact: bestTokens.content.isExact,
        keptHistoryMessages: history.length - bestDrop,
        droppedHistoryMessages: bestDrop,
        droppedExampleBlocks: totalExamples,
        contextTokens: budget.contextTokens,
      );
    }
    final exceeded = ChatAssembledRequest(
      messages: minimal,
      estimatedTokens: minimalTokens.total.value,
      contentTokens: minimalTokens.content.value,
      contentTokensExact: minimalTokens.content.isExact,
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
  final minimalTokens = count(minimal);
  final exceeded = ChatAssembledRequest(
    messages: minimal,
    estimatedTokens: minimalTokens.total.value,
    contentTokens: minimalTokens.content.value,
    contentTokensExact: minimalTokens.content.isExact,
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
