// 捕获会话设置入口的身份与切换代次，阻止迟到结果写入其他会话。
final class ChatSessionSettingsToken {
  const ChatSessionSettingsToken({
    required this.sessionId,
    required this.epoch,
  });
  final String sessionId;
  final int epoch;
}
