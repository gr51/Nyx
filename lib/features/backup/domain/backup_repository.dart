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

  Future<bool> restore(Set<BackupSection> sections);

  void discardPreview();
}

/// Opaque archive prepared while producers are paused and drained.
abstract interface class PreparedBackupExport {
  /// Opens external storage after the lifecycle lease has been released.
  Future<BackupExportOutcome> save();

  /// Always call after save settles, including cancellation/failure. Idempotent
  /// and retryable on cleanup failure; must not race an active save.
  Future<void> discard();
}
