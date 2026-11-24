// 提供只读内存资源目录与可控读取门禁，不访问平台文件或模型服务。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

class MemoryResourceCatalogRepository extends ResourceCatalogRepository {
  MemoryResourceCatalogRepository([ResourceCatalogSnapshot? snapshot])
    : catalog = snapshot ?? ResourceCatalogSnapshot();

  ResourceCatalogSnapshot catalog;
  Future<ResourceCatalogSnapshot>? loadBarrier;
  bool failLoad = false;
  int loads = 0;

  @override
  Future<ResourceCatalogSnapshot> load() async {
    loads++;
    if (failLoad) {
      throw const ResourceCatalogException(ResourceCatalogIssue.load);
    }
    return loadBarrier == null ? catalog : await loadBarrier!;
  }

  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) async =>
      throw UnsupportedError('Read-only fixture');
  @override
  Future<ResourceCatalogSnapshot> update(CatalogResource resource) async =>
      throw UnsupportedError('Read-only fixture');
  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) async =>
      throw UnsupportedError('Read-only fixture');
  @override
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  }) async => throw UnsupportedError('Read-only fixture');
}
