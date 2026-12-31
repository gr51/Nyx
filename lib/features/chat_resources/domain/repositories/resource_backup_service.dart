// 约定共享资源备份、只读恢复预览与原子追加，不保存连接密钥或插件执行授权。
import '../models/resource_catalog_snapshot.dart';

final class ResourceBackupPreview {
  ResourceBackupPreview({
    required this.expectedRevision,
    required List<CatalogResource> resources,
  }) : resources = List.unmodifiable(resources);
  final int expectedRevision;
  final List<CatalogResource> resources;
}

enum ResourceBackupIssue { empty, invalid, tooLarge, conflict, load, save, cleanup }

final class ResourceBackupException implements Exception {
  const ResourceBackupException(this.issue, {this.exportSaved = false});
  final ResourceBackupIssue issue;
  final bool exportSaved;
}

abstract interface class ResourceBackupService {
  Future<void> exportBackup();
  Future<ResourceBackupPreview?> pickRestore();
  Future<void> append(ResourceBackupPreview preview);
}
