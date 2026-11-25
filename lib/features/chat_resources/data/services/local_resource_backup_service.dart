// 协调资源包有界文档读写、只读预览与原子追加，沿用唯一平台保存通道。
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';

import '../../domain/repositories/resource_backup_service.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_bundle_identity.dart';
import 'resource_bundle_mapper.dart';
import 'resource_catalog_append.dart';

final class LocalResourceBackupService implements ResourceBackupService {
  LocalResourceBackupService(
    this.repository, {
    this.pick = pickLocalFile,
    this.save = saveLocalDocument,
  });
  final ResourceCatalogRepository repository;
  final PickLocalFile pick;
  final SaveLocalDocument save;
  @override
  Future<void> exportBackup() async {
    final snapshot = await repository.load();
    if (ResourceKind.values.every((kind) => snapshot.resources(kind).isEmpty)) {
      throw const ResourceBackupException(ResourceBackupIssue.empty);
    }
    await save(
      suggestedName: 'nyx-resource-catalog.json',
      mimeType: 'application/json',
      bytes: ResourceBundleMapper.encode(snapshot),
    );
  }

  @override
  Future<ResourceBackupPreview?> pickRestore() async {
    final file = await pick(
      extensions: const ['json'],
      maxBytes: ResourceBundleMapper.maxBytes,
    );
    if (file == null) return null;
    final current = await repository.load();
    final incoming = ResourceBundleMapper.decode(file.bytes);
    final drafts = freshBundleDrafts(incoming, current);
    if (drafts.isEmpty) {
      throw const ResourceBackupException(ResourceBackupIssue.empty);
    }
    prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
    return ResourceBackupPreview(
      expectedRevision: current.revision,
      resources: drafts,
    );
  }

  @override
  Future<void> append(ResourceBackupPreview preview) async {
    await repository.append(
      preview.resources,
      expectedRevision: preview.expectedRevision,
    );
  }
}
