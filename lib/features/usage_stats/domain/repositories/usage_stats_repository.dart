// 声明有界本地用量账本接口及可选变更通知契约。
import 'dart:async';

import '../models/usage_record.dart';
import '../models/usage_summary.dart';

/// 可选的广播失效通知；账本提交变更或从冻结恢复可读后通知当前订阅者。
/// 一次操作的多个变更可合并为一个事件，消费者收到事件后重新汇总。
abstract interface class UsageStatsChanges {
  Stream<void> get changes;
}

abstract interface class UsageStatsRepository {
  Future<void> record(UsageRecord record);
  Future<UsageSummary> summarize({
    UsagePeriod period = UsagePeriod.all,
    DateTime? now,
  });
}

/// 持久化实现可提供显式排空；关闭前由应用先停止并等待所有生成生产者。
abstract interface class UsageStatsLifecycle {
  void pauseForBackup();
  Future<void> drainForBackup();
  Future<void> resumeAfterBackup();
  void retireAfterRestore();
  Future<void> initialize();
  Future<void> flush();
  Future<void> close();
}
