// 约定资源导出边界，保存和取消不修改资源目录或会话引用。
import '../models/resource_catalog_snapshot.dart';

enum ResourceExportResult { saved, cancelled }

enum ResourceExportIssue { tooLarge, unsupported, save }

final class ResourceExportException implements Exception {
  const ResourceExportException(this.issue);
  final ResourceExportIssue issue;
}

abstract interface class ResourceExportRepository {
  Future<ResourceExportResult> export(CatalogResource resource);
}

abstract interface class QuickPhraseBatchExport {
  Future<ResourceExportResult> exportQuickPhrases(List<QuickPhrase> phrases);
}
