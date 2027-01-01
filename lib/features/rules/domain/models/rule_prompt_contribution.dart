// 定义原生规则引擎的提示词注入贡献模型及插入位置策略。

/// 提示词贡献在上下文中的插入位置。
enum RulePromptPosition { beforeSystem, afterSystem, atDepth }

/// 规则触发后产出的提示词贡献条目。
final class RulePromptContribution {
  const RulePromptContribution({
    required this.id,
    required this.content,
    this.position = RulePromptPosition.afterSystem,
    this.depth = 0,
    this.order = 100,
    this.tokenBudget,
    this.once = false,
  });

  final String id;
  final String content;
  final RulePromptPosition position;
  final int depth;
  final int order;
  final int? tokenBudget;
  final bool once;

  /// 无 tokenizer 时采用固定估算：每四个 UTF-16 代码单元计一 token。
  int get estimatedTokens => (content.length + 3) ~/ 4;

  RulePromptContribution fitBudget(int maxTokens) {
    if (estimatedTokens <= maxTokens) return this;
    var end = maxTokens <= 0 ? 0 : maxTokens * 4;
    if (end > 0) {
      final last = content.codeUnitAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end--;
    }
    return copyWith(content: content.substring(0, end));
  }

  RulePromptContribution copyWith({
    String? id,
    String? content,
    RulePromptPosition? position,
    int? depth,
    int? order,
    int? tokenBudget,
    bool? once,
  }) => RulePromptContribution(
    id: id ?? this.id,
    content: content ?? this.content,
    position: position ?? this.position,
    depth: depth ?? this.depth,
    order: order ?? this.order,
    tokenBudget: tokenBudget ?? this.tokenBudget,
    once: once ?? this.once,
  );
}
