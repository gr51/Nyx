// 描述资源导入预览、解析来源的租约和导入错误。
import 'resource_catalog_snapshot.dart';

final class ResourceImportPreview {
  const ResourceImportPreview(this.drafts, {this.isCurrent});

  final List<CatalogResource> drafts;
  final bool Function()? isCurrent;
}

enum ResourceImportIssue {
  /// The file could not be read or is not JSON text.
  unreadable,

  /// Valid JSON, but not the kind of resource asked for.
  unrecognized,

  /// More items or text than the resource may hold.
  tooLarge,
}

final class ResourceImportException implements Exception {
  const ResourceImportException(this.issue);
  final ResourceImportIssue issue;
}
