// 通过资源目录原映射器验证全量备份，支持从 SQLite 导出标准 JSON 备份并兼容旧版 JSON 恢复。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/backup_usage.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_catalog_file_store.dart';
import 'resource_catalog_mapper.dart';
import 'resource_catalog_sqlite_store.dart';
import 'resource_catalog_work.dart';

final class ResourceBackupParticipant extends FileBackupParticipant {
  ResourceBackupParticipant(this.documents);
  final Directory documents;
  static const fileName = ResourceCatalogFileStore.fileName;
  static const _sqliteFileName = ResourceCatalogSqliteStore.fileName;

  @override
  BackupSection get section => BackupSection.resources;

  @override
  int? get maxFileBytes => null;

  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(
      archivePath: fileName,
      target: File('${documents.path}/$fileName'),
      isDirectory: false,
    ),
    BackupStorageArea(
      archivePath: _sqliteFileName,
      target: File('${documents.path}/$_sqliteFileName'),
      isDirectory: false,
    ),
    BackupStorageArea(
      archivePath: '$_sqliteFileName-wal',
      target: File('${documents.path}/$_sqliteFileName-wal'),
      isDirectory: false,
    ),
    BackupStorageArea(
      archivePath: '$_sqliteFileName-shm',
      target: File('${documents.path}/$_sqliteFileName-shm'),
      isDirectory: false,
    ),
  ];

  @override
  bool accepts(String path) => path == fileName;

  @override
  Future<BackupCollection> collect(Directory sectionRoot) async {
    final jsonFile = File('${documents.path}/$fileName');
    final jsonType = await FileSystemEntity.type(
      jsonFile.path,
      followLinks: false,
    );
    if (jsonType != FileSystemEntityType.notFound) {
      return super.collect(sectionRoot);
    }

    final sqliteFile = File('${documents.path}/$_sqliteFileName');
    final sqliteType = await FileSystemEntity.type(
      sqliteFile.path,
      followLinks: false,
    );
    if (sqliteType == FileSystemEntityType.notFound) {
      return super.collect(sectionRoot);
    }
    if (sqliteType != FileSystemEntityType.file) {
      return BackupCollection(files: const [], skippedEntries: 1);
    }

    final output = File('${sectionRoot.path}/$fileName');
    final sw = Stopwatch()..start();
    try {
      final snapshot = await ResourceCatalogSqliteStore.loadSnapshotOnce(
        documents,
      );
      if (snapshot == null || _isEmptySnapshot(snapshot)) {
        return BackupCollection(files: const []);
      }
      final bytes = await runResourceCatalogWork(
        resourceCatalogInlineBytes,
        () => ResourceCatalogMapper.encode(snapshot),
      );
      if (bytes.length > maxTotalBytes) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      await output.parent.create(recursive: true);
      await output.writeAsBytes(bytes, flush: true);
      await validateRecord({fileName: output});
      debugPrint(
        '[ResourceBackupParticipant] exported json bytes=${bytes.length} '
        'in ${sw.elapsedMilliseconds}ms',
      );
      return BackupCollection(
        files: [BackupStagedFile(relativePath: fileName, byteCount: bytes.length)],
      );
    } on FileSystemException {
      await _deleteIfExists(output);
      rethrow;
    } on ResourceCatalogException catch (error) {
      await _deleteIfExists(output);
      if (error.issue == ResourceCatalogIssue.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      throw const BackupFailure(BackupFailureKind.corrupted);
    } on BackupFailure catch (failure) {
      await _deleteIfExists(output);
      if (failure.kind == BackupFailureKind.limitExceeded ||
          failure.kind == BackupFailureKind.corrupted) {
        rethrow;
      }
      return BackupCollection(files: const [], skippedEntries: 1);
    } catch (_) {
      await _deleteIfExists(output);
      return BackupCollection(files: const [], skippedEntries: 1);
    }
  }

  @override
  Future<BackupSectionUsage> measure() async {
    final jsonFile = File('${documents.path}/$fileName');
    final jsonType = await FileSystemEntity.type(
      jsonFile.path,
      followLinks: false,
    );
    if (jsonType != FileSystemEntityType.notFound) {
      return super.measure();
    }

    final sqliteFile = File('${documents.path}/$_sqliteFileName');
    final sqliteType = await FileSystemEntity.type(
      sqliteFile.path,
      followLinks: false,
    );
    if (sqliteType != FileSystemEntityType.file) {
      return super.measure();
    }

    var total = await sqliteFile.length();
    final walFile = File('${documents.path}/$_sqliteFileName-wal');
    if (await FileSystemEntity.type(walFile.path, followLinks: false) ==
        FileSystemEntityType.file) {
      total += await walFile.length();
    }
    if (total > maxTotalBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    return BackupSectionUsage(section: section, entryCount: 1, byteCount: total);
  }

  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      ResourceCatalogMapper.decode(
        await readBackupJsonFile(
          files.values.single,
          ResourceCatalogMapper.maxBytes,
        ),
      );
    } on ResourceCatalogException catch (error) {
      if (error.issue == ResourceCatalogIssue.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }

  static bool _isEmptySnapshot(ResourceCatalogSnapshot snapshot) =>
      snapshot.revision == 0 &&
      ResourceKind.values.every((kind) => snapshot.resources(kind).isEmpty);

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Ignore cleanup failure inside temporary backup staging directory.
    }
  }
}
