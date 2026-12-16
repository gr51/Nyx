// 将已保存的导入资源转换为新身份草稿，并复用整批追加预检与正则停用规则。
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../../domain/models/smart_import_preview.dart';

SmartImportPreview prepareSmartImportResources(
  SmartImportPreview preview,
  ResourceCatalogSnapshot current,
) => preview.withResources(
  prepareSmartImportResourceDrafts(preview.resources, preview.bundle, current),
  current.revision,
);

List<CatalogResource> prepareSmartImportResourceDrafts(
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
