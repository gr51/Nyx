// 将兼容页面的下载交给系统保存，并以独立操作状态承接用户等待选择器的时间。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nyx/core/platform/android_local_document_adapter.dart';
import 'package:nyx/core/platform/document_file_policy.dart';
import 'package:nyx/core/platform/local_document_port.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:path_provider/path_provider.dart';

final class TavernDocumentDownloads {
  TavernDocumentDownloads({
    LocalDocumentPort documents = const AndroidLocalDocumentAdapter(),
    Future<Directory> Function() cacheDirectory = getTemporaryDirectory,
    this.onSystemUiChanged,
    // ignore: prefer_initializing_formals
  }) : _documents = documents,
       // ignore: prefer_initializing_formals
       _cacheDirectory = cacheDirectory;

  final LocalDocumentPort _documents;
  final Future<Directory> Function() _cacheDirectory;
  final void Function(bool)? onSystemUiChanged;
  final _operations = <String, _DownloadOperation>{};
  bool _working = false;
  bool _closed = false;

  Map<String, Object?> start(
    String name,
    Map<String, dynamic> payload, {
    required String documentId,
    required bool Function() isCurrent,
  }) {
    if (_closed || !isCurrent()) throw StateError('unavailable');
    if (_working) throw StateError('busy');
    final mime = payload['mimeType'];
    final encoded = payload['base64'];
    if (!isLocalDocumentName(name) ||
        mime is! String ||
        encoded is! String ||
        encoded.isEmpty ||
        encoded.length > 64 * 1024 * 1024) {
      throw StateError('invalid');
    }
    final bytes = base64Decode(encoded);
    if (bytes.isEmpty || bytes.length > maxLocalPrivateJsonBytes) {
      throw StateError('limit');
    }
    final privateJson = bytes.length > maxLocalDocumentSaveBytes;
    if (privateJson &&
        (mime != 'application/json' ||
            !name.endsWith('.json') ||
            _documents is! LocalPrivateDocumentPort)) {
      throw StateError('limit');
    }
    final expiry = DateTime.now().subtract(const Duration(minutes: 10));
    _operations.removeWhere(
      (_, value) => value.finishedAt?.isBefore(expiry) ?? false,
    );
    if (_operations.length >= 32) throw StateError('limit');
    final id = newOpaqueId();
    final operation = _DownloadOperation(documentId);
    _operations[id] = operation;
    _working = true;
    onSystemUiChanged?.call(true);
    unawaited(_run(operation, name, mime, bytes, privateJson, isCurrent));
    return {'ok': true, 'operationId': id};
  }

  Map<String, Object?> status(String id, {required String documentId}) {
    final operation = _operations[id];
    if (_closed || operation == null || operation.documentId != documentId) {
      throw StateError('not_found');
    }
    return operation.result ?? const {'done': false};
  }

  Future<void> _run(
    _DownloadOperation operation,
    String name,
    String mime,
    Uint8List bytes,
    bool privateJson,
    bool Function() isCurrent,
  ) async {
    Directory? workspace;
    try {
      if (_closed || !isCurrent()) throw StateError('unavailable');
      final LocalDocumentSaveResult result;
      if (privateJson) {
        final cache = await _cacheDirectory();
        if (await FileSystemEntity.type(cache.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw const FileSystemException('Invalid export cache');
        }
        final root = Directory(await cache.resolveSymbolicLinks());
        workspace = await root.createTemp('nyx-plugin-export-');
        final source = File.fromUri(workspace.uri.resolve('document.json'));
        await source.create(exclusive: true);
        await source.writeAsBytes(bytes, flush: true);
        if (_closed || !isCurrent()) throw StateError('unavailable');
        result = await (_documents as LocalPrivateDocumentPort)
            .savePrivateDocument(
              sourcePath: source.path,
              suggestedName: name,
              mimeType: mime,
            );
      } else {
        result = await _documents.saveDocument(
          suggestedName: name,
          mimeType: mime,
          bytes: bytes,
        );
      }
      operation.result = {
        'done': true,
        'ok': true,
        'cancelled': result == LocalDocumentSaveResult.cancelled,
      };
    } catch (error) {
      final code = switch (error) {
        LocalDocumentSaveException(issue: LocalDocumentSaveIssue.busy) =>
          'busy',
        LocalDocumentSaveException(issue: LocalDocumentSaveIssue.unavailable) =>
          'unavailable',
        BackupDocumentException(issue: BackupDocumentIssue.busy) => 'busy',
        BackupDocumentException(issue: BackupDocumentIssue.unavailable) =>
          'unavailable',
        BackupDocumentException(issue: BackupDocumentIssue.tooLarge) => 'limit',
        StateError(message: 'unavailable') => 'unavailable',
        _ => 'save_failed',
      };
      operation.result = {'done': true, 'ok': false, 'error': code};
    } finally {
      if (workspace != null) {
        try {
          await workspace.delete(recursive: true);
        } on FileSystemException {
          operation.result = {
            'done': true,
            'ok': false,
            'error': 'save_failed',
          };
        }
      }
      operation.finishedAt = DateTime.now();
      _working = false;
      onSystemUiChanged?.call(false);
    }
  }

  void close() {
    _closed = true;
    _operations.clear();
  }
}

final class _DownloadOperation {
  _DownloadOperation(this.documentId);
  final String documentId;
  Map<String, Object?>? result;
  DateTime? finishedAt;
}
