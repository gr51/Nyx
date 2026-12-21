// 提供提示处理期间本轮用户输入、生成模式与历史消息数的只读快照。
final class NyxPluginTurnContext {
  const NyxPluginTurnContext({
    required this.userText,
    required this.generationMode,
    required this.messageCount,
  });

  final String userText;
  final String generationMode;
  final int messageCount;
}
