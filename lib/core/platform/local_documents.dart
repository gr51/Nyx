// 保留本地文档选择的顶层入口，通过纯 Dart 端口转交 Android 适配器。
import 'dart:typed_data';

import 'android_local_document_adapter.dart';
import 'local_document_port.dart';

export 'local_document_port.dart'
    show
        PickLocalDocument,
        LocalFile,
        PickLocalFile,
        LocalDocumentTooLarge,
        LocalDocumentIssue,
        LocalDocumentException;

const LocalDocumentPort _documents = AndroidLocalDocumentAdapter();

Future<Uint8List?> pickLocalDocument({
  required List<String> extensions,
  required int maxBytes,
}) async =>
    (await pickLocalFile(extensions: extensions, maxBytes: maxBytes))?.bytes;

Future<LocalFile?> pickLocalFile({
  required List<String> extensions,
  required int maxBytes,
}) => _documents.pickFile(extensions: extensions, maxBytes: maxBytes);
