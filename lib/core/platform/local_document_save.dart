// 封装用户选择目标后写入文档的平台通道，区分取消与失败且不返回磁盘路径。

import 'package:flutter/services.dart';

import 'document_file_policy.dart';

enum LocalDocumentSaveResult { saved, cancelled }

enum LocalDocumentSaveIssue { unavailable, busy, failed }

final class LocalDocumentSaveException implements Exception {
  const LocalDocumentSaveException(this.issue);

  final LocalDocumentSaveIssue issue;
}

typedef SaveLocalDocument = Future<LocalDocumentSaveResult> Function({
  required String suggestedName,
  required String mimeType,
  required Uint8List bytes,
});

const _channel = MethodChannel('app.nyx/local_documents');
const maxLocalDocumentSaveBytes = 8 * 1024 * 1024;

Future<LocalDocumentSaveResult> saveLocalDocument({
  required String suggestedName,
  required String mimeType,
  required Uint8List bytes,
}) async {
  final allowedExtension = switch (mimeType) {
    'application/json' =>
      suggestedName.endsWith('.json') || suggestedName.endsWith('.jsonl'),
    'text/plain' => suggestedName.endsWith('.txt'),
    'text/markdown' => suggestedName.endsWith('.md'),
    'image/png' => suggestedName.endsWith('.png'),
    'application/octet-stream' => suggestedName.endsWith('.charx'),
    _ => false,
  };
  if (!isLocalDocumentName(suggestedName) ||
      !allowedExtension ||
      bytes.isEmpty ||
      bytes.length > maxLocalDocumentSaveBytes) {
    throw const LocalDocumentSaveException(LocalDocumentSaveIssue.failed);
  }
  try {
    final result = await _channel.invokeMethod<Object?>('saveDocument', {
      'suggestedName': suggestedName,
      'mimeType': mimeType,
      'bytes': bytes,
    });
    return switch (result) {
      'saved' => LocalDocumentSaveResult.saved,
      'cancelled' => LocalDocumentSaveResult.cancelled,
      _ => throw const LocalDocumentSaveException(
        LocalDocumentSaveIssue.failed,
      ),
    };
  } on MissingPluginException {
    throw const LocalDocumentSaveException(LocalDocumentSaveIssue.unavailable);
  } on PlatformException catch (error) {
    if (error.code == 'cancelled' || error.code == 'canceled') {
      return LocalDocumentSaveResult.cancelled;
    }
    throw LocalDocumentSaveException(switch (error.code) {
      'unavailable' => LocalDocumentSaveIssue.unavailable,
      'busy' => LocalDocumentSaveIssue.busy,
      _ => LocalDocumentSaveIssue.failed,
    });
  }
}
