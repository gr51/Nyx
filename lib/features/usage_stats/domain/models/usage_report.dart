// 按本地日历日与用途汇总用量，服务商缺报或旧账本估算的 Token 计为未知而非 0。
import 'usage_query.dart';
import 'usage_record.dart';

/// 一项 Token 计数：[known] 只累加服务商报告的值，[unknownCount] 是缺报请求数。
final class TokenAmount {
  const TokenAmount({required this.known, required this.unknownCount, required this.requestCount});

  final int known;
  final int unknownCount;
  final int requestCount;

  /// 有请求且全部缺报时整体未知。
  bool get isUnknown => requestCount > 0 && unknownCount == requestCount;

  /// 部分缺报时 [known] 只是下界。
  bool get isPartial => unknownCount > 0 && unknownCount < requestCount;
}

class UsageCounters {
  const UsageCounters({
    required this.requestCount,
    required this.successCount,
    required this.input,
    required this.output,
    required this.total,
    this.estimatedCount = 0,
  });

  final int requestCount;
  final int successCount;
  final TokenAmount input;
  final TokenAmount output;
  final TokenAmount total;

  /// 旧账本中只有本地估算值的请求数，这些请求的 Token 计入未知。
  final int estimatedCount;

  double? get successRate => requestCount == 0 ? null : successCount / requestCount;
}

final class DailyUsageCounters extends UsageCounters {
  const DailyUsageCounters({
    required this.day,
    required super.requestCount,
    required super.successCount,
    required super.input,
    required super.output,
    required super.total,
    super.estimatedCount,
  });

  /// 本地日历日零点。
  final DateTime day;
}

final class UsageReport extends UsageCounters {
  UsageReport({
    required this.query,
    required this.asOf,
    required super.requestCount,
    required super.successCount,
    required super.input,
    required super.output,
    required super.total,
    super.estimatedCount,
    required this.untaggedCount,
    required Iterable<DailyUsageCounters> daily,
  }) : daily = List.unmodifiable(daily);

  final UsageQuery query;
  final DateTime asOf;

  /// 时间窗内未标注用途的请求数；按用途筛选时不计入结果。
  final int untaggedCount;

  /// 有界时间窗补齐每一天；全部时间只列出有请求的日期。
  final List<DailyUsageCounters> daily;

  factory UsageReport.aggregate(
    Iterable<UsageRecord> records, {
    required UsageQuery query,
    required DateTime now,
  }) {
    final end = now.toUtc();
    final start = query.startFor(now);
    final totals = _Counter();
    final buckets = <DateTime, _Counter>{};
    var untagged = 0;
    for (final record in records) {
      final t = record.timestamp;
      if (t.isAfter(end) || (start != null && t.isBefore(start))) continue;
      if (record.purpose == null) untagged++;
      if (query.purpose != null && record.purpose != query.purpose) continue;
      totals.add(record);
      final local = t.toLocal();
      buckets
          .putIfAbsent(DateTime(local.year, local.month, local.day), _Counter.new)
          .add(record);
    }
    final List<DateTime> days;
    final count = query.dayCount;
    if (start != null && count != null) {
      days = [for (var i = 0; i < count; i++) DateTime(start.year, start.month, start.day + i)];
    } else {
      days = buckets.keys.toList()..sort();
    }
    return UsageReport(
      query: query,
      asOf: end,
      requestCount: totals.count,
      successCount: totals.successes,
      input: totals.input,
      output: totals.output,
      total: totals.total,
      estimatedCount: totals.estimated,
      untaggedCount: untagged,
      daily: [for (final day in days) (buckets[day] ?? _Counter()).daily(day)],
    );
  }
}

final class _Counter {
  int count = 0, successes = 0, estimated = 0;
  int inputKnown = 0, outputKnown = 0, totalKnown = 0;
  int inputUnknown = 0, outputUnknown = 0, totalUnknown = 0;

  void add(UsageRecord record) {
    count++;
    if (record.success) successes++;
    if (record.isEstimated) {
      // 估算值不是服务商报告的用量，三项都按未知处理。
      estimated++;
      inputUnknown++;
      outputUnknown++;
      totalUnknown++;
      return;
    }
    final input = record.inputTokens;
    final output = record.outputTokens;
    if (input == null) {
      inputUnknown++;
    } else {
      inputKnown += input;
    }
    if (output == null) {
      outputUnknown++;
    } else {
      outputKnown += output;
    }
    final total = record.totalTokens ??
        (input != null && output != null ? input + output : null);
    if (total == null) {
      totalUnknown++;
    } else {
      totalKnown += total;
    }
  }

  TokenAmount _amount(int known, int unknown) =>
      TokenAmount(known: known, unknownCount: unknown, requestCount: count);

  TokenAmount get input => _amount(inputKnown, inputUnknown);
  TokenAmount get output => _amount(outputKnown, outputUnknown);
  TokenAmount get total => _amount(totalKnown, totalUnknown);

  DailyUsageCounters daily(DateTime day) => DailyUsageCounters(
    day: day,
    requestCount: count,
    successCount: successes,
    input: input,
    output: output,
    total: total,
    estimatedCount: estimated,
  );
}
