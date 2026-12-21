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

/// 仅追加目录中尚不存在的资源；遇到同 ID 不同类型抛出 conflict，修订冲突最多重试 [maxAttempts] 次。
/// 返回本次新写入的资源列表。
Future<List<CatalogResource>> appendMissingResourcesGuarded(
  ResourceCatalogRepository catalog,
  List<CatalogResource> resources, {
  void Function()? checkCurrent,
  bool readFresh = false,
  int maxAttempts = 3,
  void Function(ResourceCatalogSnapshot current, List<CatalogResource> missing)?
  onBeforeAppend,
}) async {
  if (resources.isEmpty) return const [];
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    checkCurrent?.call();
    final current = readFresh ? await catalog.read() : await catalog.load();
    checkCurrent?.call();
    final existing = {
      for (final kind in ResourceKind.values)
        for (final resource in current.resources(kind))
          resource.id: resource.kind,
    };
    final missing = <CatalogResource>[];
    for (final resource in resources) {
      final kind = existing[resource.id];
      if (kind == null) {
        missing.add(resource);
      } else if (kind != resource.kind) {
        throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
      }
    }
    if (missing.isEmpty) return const [];
    onBeforeAppend?.call(current, missing);
    try {
      final saved = await catalog.appendGuarded(
        missing,
        expectedRevision: current.revision,
        checkCurrent: checkCurrent ?? _noopCheck,
      );
      checkCurrent?.call();
      return [
        for (final draft in missing)
          for (final resource in saved.resources(draft.kind))
            if (resource.id == draft.id) resource,
      ];
    } on ResourceCatalogException catch (failure) {
      checkCurrent?.call();
      if (failure.issue != ResourceCatalogIssue.conflict ||
          attempt == maxAttempts - 1) {
        rethrow;
      }
    }
  }
  throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
}

void _noopCheck() {}
