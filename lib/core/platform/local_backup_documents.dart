// 通过平台文档选择器流式导入或另存缓存中的备份文件，不整包传输字节。
import 'package:flutter/services.dart';

import 'document_file_policy.dart';
import 'local_document_save.dart';

enum BackupDocumentIssue { unavailable, busy, failed, tooLarge }

final class BackupDocumentException implements Exception {
  const BackupDocumentException(this.issue);
  final BackupDocumentIssue issue;
  @override
  String toString() => 'BackupDocumentException(${issue.name})';
}

abstract interface class BackupDocumentsPlatform {
  Future<LocalDocumentSaveResult> save({
    required String sourcePath,
    required String suggestedName,
  });
  Future<bool> pick({required String destinationPath});
}

final class LocalBackupDocuments implements BackupDocumentsPlatform {
  const LocalBackupDocuments();
  static const _channel = MethodChannel('app.nyx/local_documents');
  @override
  Future<LocalDocumentSaveResult> save({
    required String sourcePath,
    required String suggestedName,
  }) async {
    if (!isLocalBackupPath(sourcePath) ||
        !isLocalDocumentName(suggestedName) ||
        !suggestedName.endsWith('.zip')) {
      throw const BackupDocumentException(BackupDocumentIssue.failed);
    }
    final response = await _invoke('savePrivateFile', {
      'sourcePath': sourcePath,
      'suggestedName': suggestedName,
      'mimeType': 'application/zip',
    });
    return switch (response) {
      'saved' => LocalDocumentSaveResult.saved,
      'cancelled' => LocalDocumentSaveResult.cancelled,
      _ => throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  @override
  Future<bool> pick({required String destinationPath}) async {
    if (!isLocalBackupPath(destinationPath)) {
      throw const BackupDocumentException(BackupDocumentIssue.failed);
    }
    final response = await _invoke('pickBackupFile', {
      'destinationPath': destinationPath,
    });
    return switch (response) {
      'picked' => true,
      'cancelled' => false,
      _ => throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  Future<Object?> _invoke(String method, Map<String, Object?> arguments) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      throw const BackupDocumentException(BackupDocumentIssue.unavailable);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') {
        return 'cancelled';
      }
      throw BackupDocumentException(switch (error.code) {
        'unavailable' => BackupDocumentIssue.unavailable,
        'busy' => BackupDocumentIssue.busy,
        'too_large' => BackupDocumentIssue.tooLarge,
        _ => BackupDocumentIssue.failed,
      });
    }
  }
}
