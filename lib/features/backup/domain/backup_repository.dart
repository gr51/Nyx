// 声明界面 ViewModel 依赖的全量备份存储接口。
import 'backup_preview.dart';
import 'backup_section.dart';
import 'backup_usage.dart';

enum BackupExportOutcome { saved, cancelled, failed }

abstract interface class BackupRepository {
  Map<BackupSection, int> get skippedEntries;

  Future<List<BackupSectionUsage>> measure();

  Future<BackupExportOutcome> export(Set<BackupSection> sections);

  Future<BackupPreview?> pickAndPreview({void Function()? onPicked});

  Future<bool> restore(Set<BackupSection> sections);

  void discardPreview();
}
