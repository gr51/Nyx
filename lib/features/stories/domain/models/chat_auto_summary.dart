// 描述会话作用域的自动摘要间隔、计数起点与上次自动摘要时的消息条数。
final class ChatAutoSummary {
  const ChatAutoSummary({
    this.interval = defaultInterval,
    this.baseCount,
    this.lastSummaryCount,
  });

  /// 默认每 20 条新消息自动生成一次摘要记忆。
  static const defaultInterval = 20;

  /// 可选的间隔；0 表示关闭。
  static const intervals = <int>[0, 10, 20, 50];
  static const maxCount = 0x1fffffffffffff;

  /// 每新增这么多条消息自动生成一次摘要；0 表示关闭。
  final int interval;

  /// 新消息从这里开始计数：开启时的条数，或上次自动摘要成功时的条数。
  final int? baseCount;

  /// 上次自动摘要成功保存时的消息条数；从未自动摘要时为 null。
  final int? lastSummaryCount;

  bool get enabled => interval > 0;
  bool get isDefault =>
      interval == defaultInterval &&
      baseCount == null &&
      lastSummaryCount == null;

  bool get isValid =>
      intervals.contains(interval) &&
      _validCount(baseCount) &&
      _validCount(lastSummaryCount);

  /// 距计数起点的新增条数；消息被删减到起点以下时为 0，需先 [rebasedTo]。
  int pendingSince(int count) {
    final base = baseCount ?? 0;
    return base > count ? 0 : count - base;
  }

  bool isDue(int count) => enabled && pendingSince(count) >= interval;

  /// 从关闭切到开启时以当前条数为起点，只统计此后的新消息。
  ChatAutoSummary withInterval(int value, {required int currentCount}) =>
      ChatAutoSummary(
        interval: value,
        baseCount: !enabled && value > 0 ? currentCount : baseCount,
        lastSummaryCount: lastSummaryCount,
      );

  /// 消息被删减到计数起点以下时，以当前条数为新起点。
  bool needsRebase(int count) => enabled && (baseCount ?? 0) > count;

  ChatAutoSummary rebasedTo(int count) => ChatAutoSummary(
    interval: interval,
    baseCount: count,
    lastSummaryCount: lastSummaryCount,
  );

  ChatAutoSummary withSummarized(int count) => ChatAutoSummary(
    interval: interval,
    baseCount: count,
    lastSummaryCount: count,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatAutoSummary &&
      other.interval == interval &&
      other.baseCount == baseCount &&
      other.lastSummaryCount == lastSummaryCount;

  @override
  int get hashCode => Object.hash(interval, baseCount, lastSummaryCount);
}

bool _validCount(int? value) =>
    value == null || (value >= 0 && value <= ChatAutoSummary.maxCount);
