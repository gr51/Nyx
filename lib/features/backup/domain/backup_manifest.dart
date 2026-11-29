// 定义备份清单的纯领域模型，磁盘 JSON 编解码由数据层负责。
import 'backup_section.dart';

final class BackupFileEntry {
  const BackupFileEntry({
    required this.relativePath,
    required this.byteCount,
    required this.sha256,
  });

  final String relativePath;
  final int byteCount;
  final String sha256;
}

final class BackupSectionManifest {
  BackupSectionManifest({
    required this.section,
    required this.entryCount,
    required this.byteCount,
    required List<BackupFileEntry> files,
  }) : files = List.unmodifiable(files);

  final BackupSection section;
  final int entryCount;
  final int byteCount;
  final List<BackupFileEntry> files;
}

final class BackupManifest {
  BackupManifest({
    required this.createdAt,
    required List<BackupSectionManifest> sections,
    required List<BackupFileEntry> files,
    this.containsRetiredCompatibility = false,
    this.archiveVersion = version,
  }) : sections = List.unmodifiable(sections),
       files = List.unmodifiable(files);

  static const format = 'nyx-backup';
  static const version = 2;

  final int archiveVersion;

  final DateTime createdAt;
  final List<BackupSectionManifest> sections;
  final List<BackupFileEntry> files;

  /// Legacy compatibility data is checksum-validated but never restored.
  final bool containsRetiredCompatibility;
}
