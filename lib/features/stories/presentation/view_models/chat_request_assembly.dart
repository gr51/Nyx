// 统一装配真实生成与预览请求，将资源、变量、记忆及表格规则贡献纳入提示词预算。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_request_budget.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_prompt_parts.dart';
import '../../domain/services/chat_turn_planner.dart';
import '../../domain/models/chat_prompt_variables.dart';

/// An explicit session override takes precedence over preset and model defaults.
int? resolveEffectiveContextTokens({
  int? sessionContextTokens,
  int? presetContextTokens,
  int? modelContextTokens,
}) => sessionContextTokens ?? presetContextTokens ?? modelContextTokens;

ChatAssembledRequest assembleBudgetedChatTurnRequest({
  required ChatSession session,
  required ChatTurnPlan compiled,
  ChatPromptDryRun? dryRun,
  ChatPromptVariables? promptVariables,
  DepthNote? memoryNote,
  MemoryRecallCandidates? recall,
  List<DepthNote> extraNotes = const [],
  List<DepthNote>? fallbackExtraNotes,
  String? extraSystemText,
  List<ChatMessage> trailing = const [],
  int? sessionContextTokens,
  int? modelContextTokens,
  SamplingParameters? sampling,
  int defaultReplyTokens = 1024,
  int? maxRequestBytes,
  bool throwOnExceeded = true,
  TextTokenCounter counter = const EstimatedTextTokenCounter(),
  String imageModelId = '',
}) {
  final contextTokens = resolveEffectiveContextTokens(
    sessionContextTokens: sessionContextTokens,
    presetContextTokens: compiled.preset?.contextTokens,
    modelContextTokens: modelContextTokens,
  );
  final replyTokens = sampling == null
      ? defaultReplyTokens
      : (sampling.omitMaxTokens
            ? 0
            : (sampling.maxTokens ?? defaultReplyTokens));
  final budget = ChatRequestBudget(
    contextTokens: contextTokens,
    replyTokens: replyTokens,
    maxRequestBytes: maxRequestBytes,
  );

  var activeExtraNotes = extraNotes;

  final effectiveHistory = session.applyCompaction(compiled.messages);

  ChatAssembledRequest build(
    DepthNote? note, {
    List<DepthNote> notes = const [],
  }) => session.budgetedRequestFor(
    effectiveHistory,
    budget: budget,
    preset: compiled.preset,
    lore: compiled.lore,
    macroContext: dryRun?.macros,
    memoryNote: note,
    extraNotes: [...activeExtraNotes, ...notes],
    extraSystemText: extraSystemText,
    templateVariables: promptVariables?.template,
    variables: promptVariables?.macros,
    trailing: trailing,
    throwOnExceeded: false,
    counter: counter,
    imageModelId: imageModelId,
  );

  var result = build(memoryNote);
  // 预算吃紧时先降级可选参考（如待改写原回复），再按需放弃长期记忆，避免阻塞请求。
  var usedMemoryNote = memoryNote;
  if (result.budgetExceeded && fallbackExtraNotes != null) {
    activeExtraNotes = fallbackExtraNotes;
    result = build(memoryNote);
  }
  if (result.budgetExceeded && memoryNote != null) {
    usedMemoryNote = null;
    result = build(null);
  }
  // 向量召回只填充剩余预算：先排除本轮实际保留的历史，放不下就整段放弃。
  if (recall != null && !result.budgetExceeded) {
    final kept = result.keptHistoryMessages.clamp(0, compiled.messages.length);
    final recallNote = recall.build([
      for (final message in compiled.messages.sublist(
        compiled.messages.length - kept,
      ))
        message.content,
    ], counter: counter);
    if (recallNote != null) {
      final withRecall = build(usedMemoryNote, notes: [recallNote]);
      if (!withRecall.budgetExceeded &&
          withRecall.keptHistoryMessages == result.keptHistoryMessages &&
          withRecall.droppedExampleBlocks == result.droppedExampleBlocks) {
        result = withRecall;
      }
    }
  }
  if (throwOnExceeded && result.budgetExceeded) {
    throw ChatRequestBudgetExceeded(result);
  }
  return result;
}

/// Uses the already resolved plan, including the pin-checked preset on retries.
List<ChatMessage> assembleChatTurnRequest({
  required ChatSession session,
  required ChatTurnPlan compiled,
  ChatPromptDryRun? dryRun,
  ChatPromptVariables? promptVariables,
  DepthNote? memoryNote,
  MemoryRecallCandidates? recall,
  List<DepthNote> extraNotes = const [],
  List<DepthNote>? fallbackExtraNotes,
  String? extraSystemText,
  List<ChatMessage> trailing = const [],
  int? sessionContextTokens,
  int? modelContextTokens,
  SamplingParameters? sampling,
  int defaultReplyTokens = 1024,
  int? maxRequestBytes,
  TextTokenCounter counter = const EstimatedTextTokenCounter(),
  String imageModelId = '',
}) => assembleBudgetedChatTurnRequest(
  session: session,
  compiled: compiled,
  dryRun: dryRun,
  promptVariables: promptVariables,
  memoryNote: memoryNote,
  recall: recall,
  extraNotes: extraNotes,
  fallbackExtraNotes: fallbackExtraNotes,
  extraSystemText: extraSystemText,
  trailing: trailing,
  sessionContextTokens: sessionContextTokens,
  modelContextTokens: modelContextTokens,
  sampling: sampling,
  defaultReplyTokens: defaultReplyTokens,
  maxRequestBytes: maxRequestBytes,
  counter: counter,
).messages;
