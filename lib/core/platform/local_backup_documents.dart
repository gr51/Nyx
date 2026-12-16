// 保留备份文档仓储适配入口，经统一文档端口执行私有 staging 文件导入导出。
import 'android_local_document_adapter.dart';
import 'local_document_port.dart';

export 'local_document_port.dart'
    show BackupDocumentIssue, BackupDocumentException, BackupDocumentsPlatform;

final class LocalBackupDocuments implements BackupDocumentsPlatform {
  const LocalBackupDocuments({
    this._documents = const AndroidLocalDocumentAdapter(),
  });

  final LocalDocumentPort _documents;

  // 保留平台终态回执：等待超时不会取消原生流写入，调用方须收到回执后才能清理源 staging。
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
