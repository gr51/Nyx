// 保留备份文档仓储适配入口，经统一文档端口执行私有 staging 文件导入导出。
import 'android_local_document_adapter.dart';
import 'local_document_port.dart';

export 'local_document_port.dart'
    show BackupDocumentIssue, BackupDocumentException, BackupDocumentsPlatform;

final class LocalBackupDocuments implements BackupDocumentsPlatform {
  const LocalBackupDocuments({
    LocalDocumentPort documents = const AndroidLocalDocumentAdapter(),
  }) : _documents = documents;

  final LocalDocumentPort _documents;

  @override
  Future<LocalDocumentSaveResult> save({
    required String sourcePath,
    required String suggestedName,
  }) => _documents.saveBackup(
    sourcePath: sourcePath,
    suggestedName: suggestedName,
  );

  @override
  Future<bool> pick({required String destinationPath}) =>
      _documents.pickBackup(destinationPath: destinationPath);
}
