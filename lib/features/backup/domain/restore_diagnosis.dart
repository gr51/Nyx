// 定义恢复诊断的只读快照：最近一次恢复的时间、结果、分区，以及磁盘上仍未完成的恢复事务。
import 'backup_section.dart';

enum RestoreOutcome {
  /// 全部分区已发布并完成收尾。
  restored,

  /// 发布未提交，已撤销到恢复前的数据。
  rolledBack,

  /// 回滚或收尾未完成，事务仍留在磁盘上。
  interrupted,
}

final class RestoreRecord {
  const RestoreRecord({
    required this.at,
    required this.outcome,
    required this.sections,
  });

  final DateTime at;
  final RestoreOutcome outcome;
  final Set<BackupSection> sections;
}

/// 磁盘上遗留事务的阶段。
enum PendingRestoreStage {
  /// 发布尚未提交，需要回滚。
  rollback,

  /// 已提交，只差清理恢复资料。
  cleanup,

  /// 已回滚，只差清理恢复资料。
  rollbackCleanup,
}

final class PendingRestore {
  const PendingRestore({
    required this.stage,
    required this.sections,
    required this.updatedAt,
  });

  final PendingRestoreStage stage;
  final Set<BackupSection> sections;
  final DateTime updatedAt;
}

final class RestoreDiagnosis {
  const RestoreDiagnosis({
    this.lastRestore,
    this.pending,
    this.journalUnreadable = false,
    this.historyUnreadable = false,
  });

  final RestoreRecord? lastRestore;
  final PendingRestore? pending;

  /// 恢复事务记录损坏或存在多条，启动恢复会被阻断。
  final bool journalUnreadable;

  /// 最近恢复记录无法读取；不影响数据，只是无法显示历史。
  final bool historyUnreadable;

  bool get hasIssue =>
      pending != null ||
      journalUnreadable ||
      lastRestore?.outcome == RestoreOutcome.interrupted;
}

/// 本机备份仓库提供的诊断与恢复入口。
abstract interface class RestoreDiagnosticsSource {
  Future<RestoreDiagnosis> diagnoseRestore();

  /// 重放磁盘上遗留的恢复事务；返回该事务是否为已提交方向。
  /// 调用方须先冻结全部写入者，已提交时还要重建应用状态。
  Future<bool> recoverInterruptedRestore();
}
