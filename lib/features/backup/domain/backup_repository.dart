// 声明界面 ViewModel 依赖的全量备份存储接口。
import 'backup_preview.dart';
import 'backup_section.dart';
import 'backup_usage.dart';

enum BackupExportOutcome { saved, cancelled, failed }

abstract interface class BackupRepository {
  Map<BackupSection, int> get skippedEntries;

  Future<List<BackupSectionUsage>> measure();

  /// Caller holds a lifecycle lease for the complete preparation. Only the
  /// independent archive survives release; save must run after writers resume.
  Future<PreparedBackupExport> prepareExport(Set<BackupSection> sections);

  /// Retries cleanup of failed preparations and abandoned prepared archives.
  /// The shell retains this repository until cleanup succeeds, even if UI closes.
  Future<void> cleanupExports();

  Future<BackupPreview?> pickAndPreview({void Function()? onPicked});

  /// [BackupRecoveryPending] 要求保留冻结；按句柄的提交状态重试清理或回滚。
  Future<bool> restore(Set<BackupSection> sections);

  void discardPreview();
}

/// 未完成恢复的重试句柄；调用方须保留写入冻结直到重试完成。
sealed class BackupRecoveryPending implements Exception {
  const BackupRecoveryPending(
    this.retry, {
    bool Function()? retryAvailable,
    bool Function()? committedState,
    bool Function()? commitStateConfirmed,
  }) : _retryAvailable = retryAvailable,
       _committedState = committedState,
       _commitStateConfirmed = commitStateConfirmed;

  /// 成功返回前须确认并完成磁盘决议对应的清理或回滚。
  final Future<void> Function() retry;
  final bool Function()? _retryAvailable;
  final bool Function()? _committedState;
  final bool Function()? _commitStateConfirmed;
  bool get canRetry => _retryAvailable?.call() ?? true;

  /// 决议未知时只保留冻结；重试成功后调用方重新读取提交方向。
  bool get commitDirectionConfirmed => _commitStateConfirmed?.call() ?? true;
  bool get committed;
}

/// 发布尚未提交，重试撤销已发布的参与者。
final class BackupRollbackPending extends BackupRecoveryPending {
  const BackupRollbackPending(
    super.retry, {
    super.retryAvailable,
    super.committedState,
    super.commitStateConfirmed,
  });

  Future<void> Function() get retryRollback => retry;
  @override
  bool get committed => _committedState?.call() ?? false;
}

/// 所有参与者已经发布；重试只清理旧数据，不再撤销新数据。
final class BackupCommitPending extends BackupRecoveryPending {
  const BackupCommitPending(
    super.retry, {
    super.retryAvailable,
    super.committedState,
    super.commitStateConfirmed,
  });

  @override
  bool get committed => _committedState?.call() ?? true;
}

/// Opaque archive prepared while producers are paused and drained.
abstract interface class PreparedBackupExport {
  /// Opens external storage after the lifecycle lease has been released.
  Future<BackupExportOutcome> save();

  /// Always call after save settles, including cancellation/failure. Idempotent
  /// and retryable on cleanup failure; must not race an active save.
  Future<void> discard();
}
