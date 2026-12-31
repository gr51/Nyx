// 描述会话级上下文自动压缩状态：已折叠的早期回合、滚动摘要正文与防循环水位。
/// 不可变剧情分卷：将较早连续回合封存为只读卷目，支持按卷号与关键词主动召回原文。
final class StoryVolume {
  const StoryVolume({
    required this.volumeNumber,
    required this.title,
    required this.summary,
    required this.turnIds,
    this.keywords = const [],
    this.createdAtIso = '',
  });

  final int volumeNumber;
  final String title;
  final String summary;
  final List<String> turnIds;
  final List<String> keywords;
  final String createdAtIso;

  bool get isValid =>
      volumeNumber > 0 &&
      summary.trim().isNotEmpty &&
      turnIds.isNotEmpty &&
      turnIds.every((id) => id.isNotEmpty);

  Map<String, Object?> toJson() => {
    'volumeNumber': volumeNumber,
    'title': title,
    'summary': summary,
    'turnIds': turnIds,
    if (keywords.isNotEmpty) 'keywords': keywords,
    if (createdAtIso.isNotEmpty) 'createdAtIso': createdAtIso,
  };

  factory StoryVolume.fromJson(Map<String, Object?> json) => StoryVolume(
    volumeNumber: (json['volumeNumber'] as num?)?.toInt() ?? 0,
    title: (json['title'] as String?) ?? '',
    summary: (json['summary'] as String?) ?? '',
    turnIds: List<String>.unmodifiable([
      for (final item in (json['turnIds'] as List? ?? const []))
        if (item is String && item.isNotEmpty) item,
    ]),
    keywords: List<String>.unmodifiable([
      for (final item in (json['keywords'] as List? ?? const []))
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ]),
    createdAtIso: (json['createdAtIso'] as String?) ?? '',
  );

  @override
  bool operator ==(Object other) {
    if (other is! StoryVolume) return false;
    if (other.volumeNumber != volumeNumber ||
        other.title != title ||
        other.summary != summary ||
        other.createdAtIso != createdAtIso ||
        other.turnIds.length != turnIds.length ||
        other.keywords.length != keywords.length) {
      return false;
    }
    for (var i = 0; i < turnIds.length; i++) {
      if (other.turnIds[i] != turnIds[i]) return false;
    }
    for (var i = 0; i < keywords.length; i++) {
      if (other.keywords[i] != keywords[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    volumeNumber,
    title,
    summary,
    Object.hashAll(turnIds),
    Object.hashAll(keywords),
    createdAtIso,
  );
}

final class ChatCompaction {
  const ChatCompaction({
    this.summary = '',
    this.coveredTurnIds = const [],
    this.lastTokenCount,
    this.volumes = const [],
  });

  const ChatCompaction.empty()
    : summary = '',
      coveredTurnIds = const [],
      lastTokenCount = null,
      volumes = const [];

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
  final List<StoryVolume> volumes;

  bool get isEmpty => summary.trim().isEmpty || coveredTurnIds.isEmpty;

  bool get isValid =>
      summary.length <= maxSummaryChars &&
      coveredTurnIds.length <= maxCoveredTurns &&
      coveredTurnIds.every((id) => id.isNotEmpty) &&
      (lastTokenCount == null || lastTokenCount! >= 0) &&
      volumes.every((v) => v.isValid) &&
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
        other.coveredTurnIds.length != coveredTurnIds.length ||
        other.volumes.length != volumes.length) {
      return false;
    }
    for (var i = 0; i < coveredTurnIds.length; i++) {
      if (other.coveredTurnIds[i] != coveredTurnIds[i]) return false;
    }
    for (var i = 0; i < volumes.length; i++) {
      if (other.volumes[i] != volumes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(
        summary,
        Object.hashAll(coveredTurnIds),
        lastTokenCount,
        Object.hashAll(volumes),
      );
}
