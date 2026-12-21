// 定义向量检索的全局开关、召回条数、相似度阈值与注入 token 预算。
final class MemoryVectorSettings {
  const MemoryVectorSettings({
    this.enabled = true,
    this.topK = 4,
    this.similarityPercent = 50,
    this.maxTokens = 600,
  });

  static const maxTopK = 16;
  static const maxTokenBudget = 4000;

  /// 仍需在模型设置里为「记忆向量」指定模型；未指定时整体静默关闭。
  final bool enabled;
  final int topK;

  /// 余弦相似度下限的百分数，持久化为整数以避免浮点往返误差。
  final int similarityPercent;

  /// 召回片段整体的估算 token 上限。
  final int maxTokens;

  double get threshold => similarityPercent / 100;

  bool get isValid =>
      topK >= 1 &&
      topK <= maxTopK &&
      similarityPercent >= 0 &&
      similarityPercent <= 100 &&
      maxTokens >= 0 &&
      maxTokens <= maxTokenBudget;

  bool get isDefault =>
      enabled == const MemoryVectorSettings().enabled &&
      topK == const MemoryVectorSettings().topK &&
      similarityPercent == const MemoryVectorSettings().similarityPercent &&
      maxTokens == const MemoryVectorSettings().maxTokens;

  MemoryVectorSettings copyWith({
    bool? enabled,
    int? topK,
    int? similarityPercent,
    int? maxTokens,
  }) => MemoryVectorSettings(
    enabled: enabled ?? this.enabled,
    topK: topK ?? this.topK,
    similarityPercent: similarityPercent ?? this.similarityPercent,
    maxTokens: maxTokens ?? this.maxTokens,
  );
}
