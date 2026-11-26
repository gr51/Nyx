// 统一发送、重试和预览的请求组装调用点，沿用已解析的角色预设快照并应用上下文词元与字节预算裁剪。
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_request_budget.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_turn_planner.dart';

/// Resolves the effective context window in priority order:
/// explicit session override (when present), pinned/active preset contextTokens,
/// then global model configuration contextTokens.
int? resolveEffectiveContextTokens({
  int? sessionContextTokens,
  int? presetContextTokens,
  int? modelContextTokens,
}) => sessionContextTokens ?? presetContextTokens ?? modelContextTokens;

/// Builds the full budgeted assembly result for both live turns and dry-run previews.
ChatAssembledRequest assembleBudgetedChatTurnRequest({
  required ChatSession session,
  required ChatTurnPlan compiled,
  ChatPromptDryRun? dryRun,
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
      : (sampling.omitMaxTokens ? 0 : (sampling.maxTokens ?? defaultReplyTokens));
  final budget = ChatRequestBudget(
    contextTokens: contextTokens,
    replyTokens: replyTokens,
    maxRequestBytes: maxRequestBytes,
  );
  return session.budgetedRequestFor(
    compiled.messages,
    budget: budget,
    preset: compiled.preset,
    lore: compiled.lore,
    macroContext: dryRun?.macros,
    throwOnExceeded: throwOnExceeded,
  );
}

/// Uses the already resolved plan, including the pin-checked preset on retries.
/// Never reloads the catalog or changes shared configuration during assembly.
List<ChatMessage> assembleChatTurnRequest({
  required ChatSession session,
  required ChatTurnPlan compiled,
  ChatPromptDryRun? dryRun,
  int? sessionContextTokens,
  int? modelContextTokens,
  SamplingParameters? sampling,
  int defaultReplyTokens = 1024,
  int? maxRequestBytes,
}) => assembleBudgetedChatTurnRequest(
  session: session,
  compiled: compiled,
  dryRun: dryRun,
  sessionContextTokens: sessionContextTokens,
  modelContextTokens: modelContextTokens,
  sampling: sampling,
  defaultReplyTokens: defaultReplyTokens,
  maxRequestBytes: maxRequestBytes,
).messages;
