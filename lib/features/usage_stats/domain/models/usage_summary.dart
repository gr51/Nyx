// 按 UTC 日历日汇总滚动时间窗内的请求数、成功率和估算 Token。
import 'usage_record.dart';

enum UsagePeriod { last24Hours, last7Days, last30Days, all }

class UsageTotals {
  const UsageTotals({
    required this.requestCount,
    required this.successCount,
    required this.inputTokens,
    required this.outputTokens,
  });
  final int requestCount;
  final int successCount;
  final int inputTokens;
  final int outputTokens;
  double get successRate => requestCount == 0 ? 0 : successCount / requestCount;
}

final class DailyUsage extends UsageTotals {
  const DailyUsage({
    required this.day,
    required super.requestCount,
    required super.successCount,
    required super.inputTokens,
    required super.outputTokens,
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
    final buckets = <DateTime, List<UsageRecord>>{};
    var count = 0, successes = 0, input = 0, output = 0;
    for (final record in records) {
      if (record.timestamp.isAfter(end) ||
          (start != null && record.timestamp.isBefore(start))) {
        continue;
      }
      count++;
      if (record.success) successes++;
      input += record.estimatedInputTokens;
      output += record.estimatedOutputTokens;
      final t = record.timestamp.toUtc();
      buckets
          .putIfAbsent(DateTime.utc(t.year, t.month, t.day), () => [])
          .add(record);
    }
    final days = buckets.keys.toList()..sort();
    return UsageSummary(
      period: period,
      asOf: end,
      requestCount: count,
      successCount: successes,
      inputTokens: input,
      outputTokens: output,
      daily: [
        for (final day in days)
          DailyUsage(
            day: day,
            requestCount: buckets[day]!.length,
            successCount: buckets[day]!
                .where((record) => record.success)
                .length,
            inputTokens: buckets[day]!.fold(
              0,
              (sum, record) => sum + record.estimatedInputTokens,
            ),
            outputTokens: buckets[day]!.fold(
              0,
              (sum, record) => sum + record.estimatedOutputTokens,
            ),
          ),
      ],
    );
  }
}
