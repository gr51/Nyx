// 描述会话级上下文自动压缩状态：已折叠的早期回合、滚动摘要正文与防循环水位。
final class ChatCompaction {
  const ChatCompaction({
    this.summary = '',
    this.coveredTurnIds = const [],
    this.lastTokenCount,
  });

  const ChatCompaction.empty()
    : summary = '',
      coveredTurnIds = const [],
      lastTokenCount = null;

  /// 上下文占用率达到此比例时自动触发压缩。
  static const triggerRatio = 0.85;

  /// 常规压缩时默认保留最近若干完整回合的原文，确保衔接不断层。
  static const keepRecentTurns = 6;

  /// 发生上下文超限时允许进一步收紧保留窗口，确保长对话可立即自救。
  static const overflowKeepRecentTurns = 2;

  /// 摘要正文最大字符数，避免压缩结果本身反向撑爆上下文。
  static const maxSummaryChars = 24000;

  /// 单次最多记录的已覆盖回合数。
  static const maxCoveredTurns = 10000;

  final String summary;
  final List<String> coveredTurnIds;
  final int? lastTokenCount;

  bool get isEmpty => summary.trim().isEmpty || coveredTurnIds.isEmpty;

  bool get isValid =>
      summary.length <= maxSummaryChars &&
      coveredTurnIds.length <= maxCoveredTurns &&
      coveredTurnIds.every((id) => id.isNotEmpty) &&
      (lastTokenCount == null || lastTokenCount! >= 0) &&
      (isEmpty || (summary.trim().isNotEmpty && coveredTurnIds.isNotEmpty));

  /// 若已覆盖的回合被删除（不再存在于当前会话回合列表中），则压缩摘要失效。
  bool isStaleFor(Iterable<String> liveTurnIds) {
    if (isEmpty) return false;
    final live = liveTurnIds.toSet();
    return coveredTurnIds.any((id) => !live.contains(id));
  }

  /// 计算本次请求是否达到自动压缩阈值。
  static bool shouldTrigger({
    required int estimatedTokens,
    required int? promptTokens,
    required int droppedHistoryMessages,
    bool force = false,
  }) {
    if (force || droppedHistoryMessages > 0) return true;
    if (promptTokens == null || promptTokens <= 0) return false;
    final reserve = (promptTokens * 0.2).round().clamp(1024, 16384);
    final byRatio = (promptTokens * triggerRatio).round();
    final byReserve = promptTokens - reserve;
    final threshold = byRatio < byReserve ? byRatio : byReserve;
    return estimatedTokens >= threshold;
  }

  @override
  bool operator ==(Object other) {
    if (other is! ChatCompaction) return false;
    if (other.summary != summary ||
        other.lastTokenCount != lastTokenCount ||
        other.coveredTurnIds.length != coveredTurnIds.length) {
      return false;
    }
    for (var i = 0; i < coveredTurnIds.length; i++) {
      if (other.coveredTurnIds[i] != coveredTurnIds[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(summary, Object.hashAll(coveredTurnIds), lastTokenCount);
}
