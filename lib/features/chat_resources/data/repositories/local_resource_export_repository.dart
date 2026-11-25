// 将共享世界书和正则快照编码后交给唯一平台保存入口，不更新目录。
import 'package:nyx/core/platform/local_document_save.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../services/st_resource_exporter.dart';
import '../services/st_preset_exporter.dart';
import 'local_quick_phrase_exchange_repository.dart';

final class LocalResourceExportRepository
    implements ResourceExportRepository, QuickPhraseBatchExport {
  LocalResourceExportRepository({this.save = saveLocalDocument});
  final SaveLocalDocument save;

  @override
  Future<ResourceExportResult> exportQuickPhrases(List<QuickPhrase> phrases) =>
      saveQuickPhraseExport(phrases, save: save);

  @override
  Future<ResourceExportResult> export(CatalogResource resource) async {
    if (resource is QuickPhrase) {
      return saveQuickPhraseExport([resource], save: save);
    }
    try {
      final bytes = resource is Preset
          ? StPresetExporter.encode(resource)
          : exportStResource(resource);
      final result = await save(
        suggestedName: stResourceExportFilename(resource),
        mimeType: 'application/json',
        bytes: bytes,
      );
      return result == LocalDocumentSaveResult.saved
          ? ResourceExportResult.saved
          : ResourceExportResult.cancelled;
    } on StResourceExportTooLarge {
      throw const ResourceExportException(ResourceExportIssue.tooLarge);
    } on ArgumentError {
      throw const ResourceExportException(ResourceExportIssue.unsupported);
    } on LocalDocumentSaveException {
      throw const ResourceExportException(ResourceExportIssue.save);
    }
  }
}
