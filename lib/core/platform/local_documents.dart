// 封装本地文档选择与限量读取，隔离文件选择器的平台接口。
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;

import 'document_file_policy.dart';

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

enum LocalDocumentIssue { unavailable, busy, failed }

final class LocalDocumentException implements Exception {
  const LocalDocumentException(this.issue);
  final LocalDocumentIssue issue;
}

// Android 文件选择器使用固定请求码，同一时间只能有一个选择或读取任务。
bool _pickingLocalFile = false;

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
    'zip': [
      'application/zip',
      'application/x-zip-compressed',
      'application/octet-stream',
    ],
    'jpg': ['image/jpeg'],
    'jpeg': ['image/jpeg'],
    'webp': ['image/webp'],
  };
  if (maxBytes <= 0 ||
      extensions.isEmpty ||
      extensions.any((extension) => !mimeTypes.containsKey(extension))) {
    throw ArgumentError('Invalid local document limits or extensions');
  }
  if (_pickingLocalFile) {
    throw const LocalDocumentException(LocalDocumentIssue.busy);
  }
  _pickingLocalFile = true;
  try {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          extensions: extensions,
          mimeTypes: {
            for (final extension in extensions) ...mimeTypes[extension]!,
          }.toList(),
        ),
      ],
    );
    if (file == null) return null;
    if (!isLocalDocumentName(file.name)) {
      throw const LocalDocumentException(LocalDocumentIssue.failed);
    }
    if (await file.length() > maxBytes) throw const LocalDocumentTooLarge();

    final bytes = BytesBuilder();
    await for (final chunk in file.openRead()) {
      if (chunk.length > maxBytes - bytes.length) {
        throw const LocalDocumentTooLarge();
      }
      bytes.add(chunk);
    }
    return (name: file.name, bytes: bytes.takeBytes());
  } on MissingPluginException {
    throw const LocalDocumentException(LocalDocumentIssue.unavailable);
  } on PlatformException catch (error) {
    if (error.code == 'cancelled' || error.code == 'canceled') return null;
    if (error.code == 'too_large') throw const LocalDocumentTooLarge();
    throw LocalDocumentException(switch (error.code) {
      'unavailable' || 'channel-error' => LocalDocumentIssue.unavailable,
      'busy' => LocalDocumentIssue.busy,
      _ => LocalDocumentIssue.failed,
    });
  } finally {
    _pickingLocalFile = false;
  }
}
