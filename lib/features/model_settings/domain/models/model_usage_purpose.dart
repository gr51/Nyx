// 列出可单独分配模型连接的请求用途；主聊天始终使用当前目标。

enum ModelUsagePurpose {
  /// 主聊天，固定解析为当前目标，不单独保存。
  chat,

  /// 长期记忆摘要。
  summary,

  /// 消息与输入翻译。
  translate,

  /// 后台决策与插件辅助请求。
  decision,

  /// 记忆向量检索的 embedding 请求；未指定时不回退主模型，向量检索关闭。
  embedding,

  /// 生图前的剧情画面与角色形象提炼；未指定时沿用摘要或主模型。
  imagePrompt;

  /// 可在用途映射中单独指定连接的用途。
  static const assignable = [
    summary,
    imagePrompt,
    translate,
    decision,
    embedding,
  ];

  /// 未单独指定时是否沿用主聊天目标。
  bool get inheritsCurrentTarget => this != embedding;
}
