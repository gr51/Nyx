// 提供内存资源目录替身：可控读取门禁与失败，写入按修订检查，不访问平台文件或模型服务。
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

class MemoryResourceCatalogRepository extends ResourceCatalogRepository {
  MemoryResourceCatalogRepository([ResourceCatalogSnapshot? snapshot])
    : catalog = snapshot ?? ResourceCatalogSnapshot();

  ResourceCatalogSnapshot catalog;
  Future<ResourceCatalogSnapshot>? loadBarrier;
  bool failLoad = false;
  ResourceCatalogIssue? saveFailure;
  int loads = 0;
  int saves = 0;

  @override
  Future<ResourceCatalogSnapshot> load() async {
    loads++;
    if (failLoad) {
      throw const ResourceCatalogException(ResourceCatalogIssue.load);
    }
    return loadBarrier == null ? catalog : await loadBarrier!;
  }

  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) =>
      _edit((values) {
        if (resource.revision != 0 ||
            values.any((value) => value.id == resource.id)) {
          _conflict();
        }
        values.add(resource.withRevision(catalog.revision + 1));
        return catalog.defaultPresetId;
      });

  @override
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) async {
    saves++;
    if (saveFailure case final issue?) throw ResourceCatalogException(issue);
    final next = prepareCatalogAppend(
      catalog,
      drafts,
      expectedRevision: expectedRevision,
    );
    catalog = next;
    notifyChanged();
    return next;
  }

  @override
  Future<ResourceCatalogSnapshot> update(CatalogResource resource) =>
      _edit((values) {
        values[_index(values, resource)] = resource.withRevision(
          catalog.revision + 1,
        );
        return catalog.defaultPresetId;
      });

  @override
  Future<ResourceCatalogSnapshot> updateGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit((values) {
    if (catalog.revision != expectedRevision) _conflict();
    values[_index(values, resource)] = resource.withRevision(
      catalog.revision + 1,
    );
    return catalog.defaultPresetId;
  }, beforePublish: checkCurrent);

  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) =>
      _edit((values) {
        values.removeAt(_index(values, resource));
        return catalog.defaultPresetId == resource.id
            ? null
            : catalog.defaultPresetId;
      });

  @override
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  }) => _edit((values) {
    if (catalog.revision != expectedRevision) _conflict();
    return id;
  });

  /// [change] edits the resources in place and returns the default preset.
  Future<ResourceCatalogSnapshot> _edit(
    String? Function(List<CatalogResource> values) change, {
    void Function()? beforePublish,
  }) async {
    saves++;
    if (saveFailure case final issue?) throw ResourceCatalogException(issue);
    final values = <CatalogResource>[
      for (final kind in ResourceKind.values) ...catalog.resources(kind),
    ];
    final defaultPresetId = change(values);
    final next = ResourceCatalogSnapshot(
      revision: catalog.revision + 1,
      defaultPresetId: defaultPresetId,
      presets: values.whereType<Preset>().toList(),
      worldbooks: values.whereType<Worldbook>().toList(),
      regexRules: values.whereType<RegexRule>().toList(),
      quickPhrases: values.whereType<QuickPhrase>().toList(),
    );
    beforePublish?.call();
    catalog = next;
    notifyChanged();
    return catalog;
  }

  int _index(List<CatalogResource> values, CatalogResource resource) {
    final index = values.indexWhere(
      (value) => value.id == resource.id && value.kind == resource.kind,
    );
    if (index < 0 || values[index].revision != resource.revision) _conflict();
    return index;
  }

  Never _conflict() =>
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
}
