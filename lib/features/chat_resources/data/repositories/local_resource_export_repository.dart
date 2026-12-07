// 将共享资源编码为 Nyx 原生文档，交给统一平台保存入口。
import 'package:nyx/core/platform/local_document_save.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../services/resource_bundle_mapper.dart';
import '../services/resource_catalog_mapper.dart';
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
      ResourceCatalogMapper.validateResource(resource);
      final committed = resource.withRevision(1);
      final bytes = ResourceBundleMapper.encode(
        ResourceCatalogSnapshot(
          revision: 1,
          presets: [if (committed is Preset) committed],
          worldbooks: [if (committed is Worldbook) committed],
          regexRules: [if (committed is RegexRule) committed],
        ),
      );
      final result = await save(
        suggestedName: _resourceExportFilename(resource.name),
        mimeType: 'application/json',
        bytes: bytes,
      );
      return result == LocalDocumentSaveResult.saved
          ? ResourceExportResult.saved
          : ResourceExportResult.cancelled;
    } on ResourceCatalogException catch (failure) {
      throw ResourceExportException(
        failure.issue == ResourceCatalogIssue.tooLarge
            ? ResourceExportIssue.tooLarge
            : ResourceExportIssue.unsupported,
      );
    } on ArgumentError {
      throw const ResourceExportException(ResourceExportIssue.unsupported);
    } on LocalDocumentSaveException {
      throw const ResourceExportException(ResourceExportIssue.save);
    }
  }
}

String _resourceExportFilename(String name) {
  final safe = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f-\x9f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^\.+'), '')
      .trim();
  var end = safe.length > 80 ? 80 : safe.length;
  if (end > 0 &&
      end < safe.length &&
      safe.codeUnitAt(end - 1) >= 0xd800 &&
      safe.codeUnitAt(end - 1) <= 0xdbff) {
    end--;
  }
  final stem = safe.isEmpty ? 'resource' : safe.substring(0, end);
  return '$stem.nyx-resource.json';
}
