// 表示经完整索引、哈希和路径校验后的待恢复备份概要。
import 'backup_section.dart';
import 'backup_usage.dart';

final class BackupPreview {
  BackupPreview({
    required this.createdAt,
    required List<BackupSectionUsage> sections,
    required Set<BackupSection> availableSections,
    this.containsRetiredCompatibility = false,
  }) : sections = List.unmodifiable(sections),
       availableSections = Set.unmodifiable(availableSections);

  final DateTime createdAt;
  final List<BackupSectionUsage> sections;
  final Set<BackupSection> availableSections;

  /// Legacy compatibility data is retained and verified but cannot be restored.
  final bool containsRetiredCompatibility;
}
