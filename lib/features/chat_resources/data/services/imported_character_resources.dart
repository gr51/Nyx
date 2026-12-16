// 为直接角色导入保存插件附带的资源副本，并在目录发布时复核插件租约。
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_bundle_identity.dart';
import 'resource_catalog_append.dart';
import 'resource_catalog_work.dart';

Future<void> adoptImportedCharacterResources(
  ResourceCatalogRepository catalog,
  CharacterImportDraft draft,
) async {
  if (draft.importedResources.isEmpty) return;
  void checkCurrent() {
    if (draft.importerIsCurrent?.call() == false) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
  }

  checkCurrent();
  var current = await catalog.load();
  checkCurrent();
  final resources = await _prepareResources(draft.importedResources, current);
  checkCurrent();
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      await catalog.appendGuarded(
        resources,
        expectedRevision: current.revision,
        checkCurrent: checkCurrent,
      );
      return;
    } on ResourceCatalogException catch (failure) {
      if (failure.issue != ResourceCatalogIssue.conflict || attempt == 2) {
        rethrow;
      }
      checkCurrent();
      current = await catalog.load();
      checkCurrent();
    }
  }
}

Future<List<CatalogResource>> _prepareResources(
  List<CatalogResource> resources,
  ResourceCatalogSnapshot current,
) => runResourceCatalogWork(
  ResourceCatalogEdit(
    ResourceCatalogEditKind.append,
    drafts: [
      ...resources,
      for (final kind in ResourceKind.values) ...current.resources(kind),
    ],
  ).inputSize,
  () {
    final incoming = ResourceCatalogSnapshot(
      revision: 1,
      presets: [
        for (final value in resources.whereType<Preset>())
          value.withRevision(1),
      ],
      worldbooks: [
        for (final value in resources.whereType<Worldbook>())
          value.withRevision(1),
      ],
      regexRules: [
        for (final value in resources.whereType<RegexRule>())
          value.withRevision(1),
      ],
      quickPhrases: [
        for (final value in resources.whereType<QuickPhrase>())
          value.withRevision(1),
      ],
    );
    final drafts = freshBundleDrafts(incoming, current);
    prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
    return drafts;
  },
);
