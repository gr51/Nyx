// 定义各 feature 备份参与者的跨层数据契约，隔离分区布局与恢复事务。
import 'dart:io';

import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_usage.dart';

final class BackupStagedFile {
  const BackupStagedFile({
    required this.relativePath,
    required this.byteCount,
  });

  final String relativePath;
  final int byteCount;
}

final class BackupCollection {
  BackupCollection({
    required List<BackupStagedFile> files,
    this.skippedEntries = 0,
  }) : files = List.unmodifiable(files);

  final List<BackupStagedFile> files;
  final int skippedEntries;
}

abstract interface class BackupCommit {
  Future<void> rollback();

  Future<void> finalizeCommit();
}

/// Carries a commit whose automatic rollback failed so the transaction owner
/// can retry rollback instead of losing the only remaining recovery handle.
final class BackupCommitFailure implements Exception {
  const BackupCommitFailure(this.commit);

  final BackupCommit commit;
}

abstract interface class BackupSectionParticipant {
  BackupSection get section;

  /// Copies only readable, validated records into [sectionRoot].
  Future<BackupCollection> collect(Directory sectionRoot);

  /// Strictly validates every staged file before any destination is changed.
  Future<void> validate(Directory sectionRoot);

  /// Replaces this section as a whole. Throws before changing data when the
  /// staged tree is invalid; a returned commit supports rollback until finalize.
  Future<BackupCommit> publish(
    Directory sectionRoot,
    Directory rollbackRoot,
  );

  Future<BackupSectionUsage> measure();
}
