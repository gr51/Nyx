// 声明有界本地用量账本的写入与时间窗聚合接口。
import '../models/usage_record.dart';
import '../models/usage_summary.dart';

abstract interface class UsageStatsRepository {
  Future<void> record(UsageRecord record);
  Future<UsageSummary> summarize({
    UsagePeriod period = UsagePeriod.all,
    DateTime? now,
  });
}
