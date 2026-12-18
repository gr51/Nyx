// 将已保存的导入资源转换为新身份草稿，并复用整批追加预检。
import 'package:nyx/features/chat_resources/data/services/resource_import_preparer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../../domain/models/smart_import_preview.dart';

SmartImportPreview prepareSmartImportResources(
  SmartImportPreview preview,
  ResourceCatalogSnapshot current,
) => preview.withResources(
  prepareImportedResourceDrafts(preview.resources, preview.bundle, current),
  current.revision,
);

List<CatalogResource> prepareSmartImportResourceDrafts(
  List<CatalogResource> resources,
  ResourceCatalogSnapshot? bundle,
  ResourceCatalogSnapshot current,
) => prepareImportedResourceDrafts(resources, bundle, current);
