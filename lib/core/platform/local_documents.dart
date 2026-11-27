// 封装本地文档选择与限量读取，隔离文件选择器的平台接口。
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

typedef PickLocalDocument = Future<Uint8List?> Function({
  required List<String> extensions,
  required int maxBytes,
});

/// A picked file together with the name it had where it was picked.
typedef LocalFile = ({String name, Uint8List bytes});

typedef PickLocalFile = Future<LocalFile?> Function({
  required List<String> extensions,
  required int maxBytes,
});

final class LocalDocumentTooLarge implements Exception {
  const LocalDocumentTooLarge();
}

Future<Uint8List?> pickLocalDocument({
  required List<String> extensions,
  required int maxBytes,
}) async =>
    (await pickLocalFile(extensions: extensions, maxBytes: maxBytes))?.bytes;

Future<LocalFile?> pickLocalFile({
  required List<String> extensions,
  required int maxBytes,
}) async {
  const mimeTypes = {
    'png': ['image/png'],
    'json': ['application/json'],
    'jsonl': ['application/json'],
    'charx': ['application/zip', 'application/octet-stream'],
    'zip': ['application/zip', 'application/x-zip-compressed', 'application/octet-stream'],
    'jpg': ['image/jpeg'],
    'jpeg': ['image/jpeg'],
    'webp': ['image/webp'],
  };
  final file = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        extensions: extensions,
        mimeTypes: {for (final extension in extensions) ...mimeTypes[extension]!}.toList(),
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > maxBytes) throw const LocalDocumentTooLarge();

  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (chunk.length > maxBytes - bytes.length) {
      throw const LocalDocumentTooLarge();
    }
    bytes.add(chunk);
  }
  return (name: file.name, bytes: bytes.takeBytes());
}
