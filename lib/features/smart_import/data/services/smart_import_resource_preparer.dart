// 复用资源备份身份重建与整批追加预检，保持同名追加、默认选择及正则停用规则。
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../../domain/models/smart_import_preview.dart';

SmartImportPreview prepareSmartImportResources(
  SmartImportPreview preview,
  ResourceCatalogSnapshot current,
) {
  final bundle = preview.bundle;
  final drafts = bundle == null ? preview.resources : freshBundleDrafts(bundle, current);
  prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
  return preview.withResources(drafts, current.revision);
}
