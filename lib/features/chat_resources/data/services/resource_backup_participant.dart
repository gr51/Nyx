// 通过资源目录原映射器验证全量备份，不改变既有资源备份服务。
import 'dart:io';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_catalog_file_store.dart';
import 'resource_catalog_mapper.dart';

final class ResourceBackupParticipant extends FileBackupParticipant {
  ResourceBackupParticipant(this.documents);
  final Directory documents;
  static const fileName = ResourceCatalogFileStore.fileName;
  @override
  BackupSection get section => BackupSection.resources;
  @override
  int? get maxFileBytes => null;
  @override
  List<BackupStorageArea> get areas => [BackupStorageArea(archivePath: fileName,
    target: File('${documents.path}/$fileName'), isDirectory: false)];
  @override
  bool accepts(String path) => path == fileName;
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      ResourceCatalogMapper.decode(await readBackupJsonFile(files.values.single, ResourceCatalogMapper.maxBytes));
    } on ResourceCatalogException catch (error) {
      if (error.issue == ResourceCatalogIssue.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }
}
