// 按 UTC 日历日汇总请求数、成功率和服务商报告的 Token，区分旧账本的估算值。
import 'usage_record.dart';

enum UsagePeriod { last24Hours, last7Days, last30Days, all }

class UsageTotals {
  const UsageTotals({
    required this.requestCount,
    required this.successCount,
    required this.inputTokens,
    required this.outputTokens,
    this.estimatedInputTokens = 0,
    this.estimatedOutputTokens = 0,
    this.completeUsageCount = 0,
    this.reportedTotalTokens = 0,
  });
  final int requestCount;
  final int successCount;
  // 兼容旧汇总接口；真实用量只读取 reported 系列。
  final int inputTokens;
  final int outputTokens;
  final int estimatedInputTokens;
  final int estimatedOutputTokens;
  final int completeUsageCount;
  final int reportedTotalTokens;
  int get reportedInputTokens => inputTokens - estimatedInputTokens;
  int get reportedOutputTokens => outputTokens - estimatedOutputTokens;
  double get successRate => requestCount == 0 ? 0 : successCount / requestCount;
}

final class DailyUsage extends UsageTotals {
  const DailyUsage({
    required this.day,
    required super.requestCount,
    required super.successCount,
    required super.inputTokens,
    required super.outputTokens,
    super.estimatedInputTokens,
    super.estimatedOutputTokens,
    super.completeUsageCount,
    super.reportedTotalTokens,
  });
  final DateTime day;
}

final class UsageSummary extends UsageTotals {
  UsageSummary({
    required this.period,
    required this.asOf,
    required super.requestCount,
    required super.successCount,
    required super.inputTokens,
    required super.outputTokens,
    super.estimatedInputTokens,
    super.estimatedOutputTokens,
    super.completeUsageCount,
    super.reportedTotalTokens,
    required Iterable<DailyUsage> daily,
  }) : daily = List.unmodifiable(daily);

  final UsagePeriod period;
  final DateTime asOf;
  final List<DailyUsage> daily;

  factory UsageSummary.aggregate(
    Iterable<UsageRecord> records, {
    required UsagePeriod period,
    required DateTime now,
  }) {
    final end = now.toUtc();
    final duration = switch (period) {
      UsagePeriod.last24Hours => const Duration(hours: 24),
      UsagePeriod.last7Days => const Duration(days: 7),
      UsagePeriod.last30Days => const Duration(days: 30),
      UsagePeriod.all => null,
    };
    final start = duration == null ? null : end.subtract(duration);
    final totals = _UsageCounter();
    final buckets = <DateTime, _UsageCounter>{};
    for (final record in records) {
      final t = record.timestamp;
      if (t.isAfter(end) || (start != null && t.isBefore(start))) continue;
      totals.add(record);
      buckets
          .putIfAbsent(DateTime.utc(t.year, t.month, t.day), _UsageCounter.new)
          .add(record);
    }
    final days = buckets.keys.toList()..sort();
    return UsageSummary(
      period: period,
      asOf: end,
      requestCount: totals.count,
      successCount: totals.successes,
      inputTokens: totals.input,
      outputTokens: totals.output,
      estimatedInputTokens: totals.estimatedInput,
      estimatedOutputTokens: totals.estimatedOutput,
      completeUsageCount: totals.completeUsageCount,
      reportedTotalTokens: totals.reportedTotal,
      daily: [for (final day in days) buckets[day]!.daily(day)],
    );
  }
}

final class _UsageCounter {
  int count = 0, successes = 0, input = 0, output = 0;
  int estimatedInput = 0, estimatedOutput = 0, completeUsageCount = 0;
  int reportedTotal = 0;

  void add(UsageRecord record) {
    count++;
    if (record.success) successes++;
    input += record.inputTokens ?? 0;
    output += record.outputTokens ?? 0;
    if (record.isEstimated) {
      estimatedInput += record.inputTokens!;
      estimatedOutput += record.outputTokens!;
    } else {
      reportedTotal +=
          record.totalTokens ??
          (record.inputTokens ?? 0) + (record.outputTokens ?? 0);
      if (record.inputTokens != null && record.outputTokens != null) {
        completeUsageCount++;
      }
    }
  }

  DailyUsage daily(DateTime day) => DailyUsage(
    day: day,
    requestCount: count,
    successCount: successes,
    inputTokens: input,
    outputTokens: output,
    estimatedInputTokens: estimatedInput,
    estimatedOutputTokens: estimatedOutput,
    completeUsageCount: completeUsageCount,
    reportedTotalTokens: reportedTotal,
  );
}
