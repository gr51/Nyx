// 统一发送、重试和预览的请求组装调用点，沿用已解析的角色预设快照并保留预算接入边界。
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_turn_planner.dart';

/// Uses the already resolved plan, including the pin-checked preset on retries.
/// Never reloads the catalog or changes shared configuration during assembly.
List<ChatMessage> assembleChatTurnRequest({
  required ChatSession session,
  required ChatTurnPlan compiled,
  ChatPromptDryRun? dryRun,
}) {
  // TODO(context-budget): 接入预算核心时在此统一处理真实请求和 dry-run。
  // 有效上下文窗口按显式会话 override、compiled.preset?.contextTokens、
  // ModelConfiguration.contextTokens 的顺序解析，再传入核心的实际预算字段；
  // 回复预留使用该次发送/重试冻结的 sampling，而非重新读取当前覆盖。
  // 当前会话类型没有上下文 override，目标树也尚无可调用的预算组装 API；
  // 此处不做预算裁剪，不用世界书字符预算或回复 maxTokens 代替上下文窗口。
  return session.requestFor(
    compiled.messages,
    preset: compiled.preset,
    lore: compiled.lore,
    macroContext: dryRun?.macros,
  );
}
