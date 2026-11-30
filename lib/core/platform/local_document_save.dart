// 保留本地文档另存的顶层入口与公开类型，由文档端口隔离原生通信。
import 'dart:typed_data';

import 'android_local_document_adapter.dart';
import 'local_document_port.dart';

export 'local_document_port.dart'
    show
        LocalDocumentSaveResult,
        LocalDocumentSaveIssue,
        LocalDocumentRecovery,
        LocalDocumentSaveException,
        SaveLocalDocument,
        maxLocalDocumentSaveBytes;

const LocalDocumentPort _documents = AndroidLocalDocumentAdapter();

Future<LocalDocumentSaveResult> saveLocalDocument({
  required String suggestedName,
  required String mimeType,
  required Uint8List bytes,
}) => _documents.saveDocument(
  suggestedName: suggestedName,
  mimeType: mimeType,
  bytes: bytes,
);
