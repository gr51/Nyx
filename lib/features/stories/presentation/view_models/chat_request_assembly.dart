// 统一装配真实生成与预览请求，将资源、变量、记忆及表格规则贡献纳入提示词预算。
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_request_budget.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_prompt_parts.dart';
import '../../domain/services/chat_turn_planner.dart';
import '../../domain/variables/chat_prompt_variables.dart';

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
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  List<ChatMessage> trailing = const [],
  int? sessionContextTokens,
  int? modelContextTokens,
  SamplingParameters? sampling,
  int defaultReplyTokens = 1024,
  int? maxRequestBytes,
  bool throwOnExceeded = true,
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

  ChatAssembledRequest build(DepthNote? note) => session.budgetedRequestFor(
    compiled.messages,
    budget: budget,
    preset: compiled.preset,
    lore: compiled.lore,
    macroContext: dryRun?.macros,
    memoryNote: note,
    extraNotes: extraNotes,
    extraSystemText: extraSystemText,
    templateVariables: promptVariables?.template,
    variables: promptVariables?.macros,
    trailing: trailing,
    throwOnExceeded: false,
  );

  var result = build(memoryNote);
  // Optional memory must not prevent a request that fits without it.
  if (result.budgetExceeded && memoryNote != null) result = build(null);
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
  List<DepthNote> extraNotes = const [],
  String? extraSystemText,
  List<ChatMessage> trailing = const [],
  int? sessionContextTokens,
  int? modelContextTokens,
  SamplingParameters? sampling,
  int defaultReplyTokens = 1024,
  int? maxRequestBytes,
}) => assembleBudgetedChatTurnRequest(
  session: session,
  compiled: compiled,
  dryRun: dryRun,
  promptVariables: promptVariables,
  memoryNote: memoryNote,
  extraNotes: extraNotes,
  extraSystemText: extraSystemText,
  trailing: trailing,
  sessionContextTokens: sessionContextTokens,
  modelContextTokens: modelContextTokens,
  sampling: sampling,
  defaultReplyTokens: defaultReplyTokens,
  maxRequestBytes: maxRequestBytes,
).messages;
