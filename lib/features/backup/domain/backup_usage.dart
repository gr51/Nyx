// 表示单个备份分区的文件数量与字节数，模型分区使用无凭据快照的逻辑大小。
import 'backup_section.dart';

final class BackupSectionUsage {
  const BackupSectionUsage({
    required this.section,
    required this.entryCount,
    required this.byteCount,
  });

  final BackupSection section;
  final int entryCount;
  final int byteCount;
}
