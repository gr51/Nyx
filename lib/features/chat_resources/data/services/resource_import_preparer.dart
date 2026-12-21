// 将已保存的导入资源转换为新身份草稿，并复用整批追加预检。
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_bundle_identity.dart';
import 'resource_catalog_append.dart';

List<CatalogResource> prepareImportedResourceDrafts(
  List<CatalogResource> resources,
  ResourceCatalogSnapshot? bundle,
  ResourceCatalogSnapshot current,
) {
  var incoming = bundle;
  if (incoming == null && resources.any((resource) => resource.revision > 0)) {
    final committed = [
      for (final resource in resources)
        resource.revision == 0 ? resource.withRevision(1) : resource,
    ];
    incoming = ResourceCatalogSnapshot(
      revision: committed.fold<int>(
        1,
        (revision, resource) =>
            resource.revision > revision ? resource.revision : revision,
      ),
      presets: committed.whereType<Preset>().toList(),
      worldbooks: committed.whereType<Worldbook>().toList(),
      regexRules: committed.whereType<RegexRule>().toList(),
      quickPhrases: committed.whereType<QuickPhrase>().toList(),
    );
  }
  final drafts = incoming == null
      ? resources
      : freshBundleDrafts(incoming, current);
  prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
  return drafts;
}
