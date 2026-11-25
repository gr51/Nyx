// 通过唯一平台入口读取和导出纯文本快捷短语，不执行导入内容。
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/models/quick_phrase_exchange.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../services/quick_phrase_codec.dart';

Future<QuickPhraseImportPreview?> pickQuickPhraseImport({
  PickLocalFile pick = pickLocalFile,
}) async {
  final file = await pick(
    extensions: const ['json'],
    maxBytes: QuickPhraseCodec.maxBytes,
  );
  if (file == null) return null;
  return QuickPhraseCodec.decode(file.bytes);
}

Future<ResourceExportResult> saveQuickPhraseExport(
  List<QuickPhrase> phrases, {
  SaveLocalDocument save = saveLocalDocument,
}) async {
  try {
    final result = await save(
      suggestedName: 'nyx-quick-phrases.json',
      mimeType: 'application/json',
      bytes: QuickPhraseCodec.encode(phrases),
    );
    return result == LocalDocumentSaveResult.saved
        ? ResourceExportResult.saved
        : ResourceExportResult.cancelled;
  } on QuickPhraseExchangeException catch (failure) {
    throw ResourceExportException(
      failure.issue == QuickPhraseExchangeIssue.tooLarge
          ? ResourceExportIssue.tooLarge
          : ResourceExportIssue.unsupported,
    );
  } on LocalDocumentSaveException {
    throw const ResourceExportException(ResourceExportIssue.save);
  }
}
