// 构造修订受保护的整批追加快照，保留默认资源并在写入前校验完整目录。
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_catalog_mapper.dart';

ResourceCatalogSnapshot prepareCatalogAppend(
  ResourceCatalogSnapshot current,
  List<CatalogResource> drafts, {
  required int expectedRevision,
}) {
  if (current.revision != expectedRevision) {
    throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
  }
  if (current.revision >= ResourceCatalogLimits.revision) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  ResourceCatalogMapper.validateCatalogInvariants(current);
  if (drafts.isEmpty || drafts.any((resource) => resource.revision != 0)) {
    throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
  }
  final ids = {
    for (final kind in ResourceKind.values)
      for (final resource in current.resources(kind)) resource.id,
  };
  for (final resource in drafts) {
    ResourceCatalogMapper.validateResource(resource);
    if (!ids.add(resource.id)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
  }
  final revision = current.revision + 1;
  final added = [
    for (final resource in drafts) resource.withRevision(revision),
  ];
  final next = current.copyWith(
    revision: revision,
    presets: [...current.presets, ...added.whereType<Preset>()],
    worldbooks: [...current.worldbooks, ...added.whereType<Worldbook>()],
    regexRules: [...current.regexRules, ...added.whereType<RegexRule>()],
    quickPhrases: [...current.quickPhrases, ...added.whereType<QuickPhrase>()],
  );
  ResourceCatalogMapper.validateCatalogInvariants(next);
  return next;
}
