// 实现 Android 本地文档端口，集中限量读取、系统另存与备份 staging 通道映射。
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import 'document_file_policy.dart';
import 'local_document_port.dart';

final class AndroidLocalDocumentAdapter
    implements LocalDocumentPort, LocalPrivateDocumentPort {
  const AndroidLocalDocumentAdapter();

  static const _channel = MethodChannel('app.nyx/local_documents');

  static LocalDocumentRecovery? _recoveryFromDetails(Object? details) =>
      details is Map && details['recovery'] == 'review_destination'
          ? LocalDocumentRecovery.reviewDestination
          : null;

  static bool _interruptedFromDetails(Object? details) =>
      details is Map && details['interrupted'] == true;

  // 跨适配器实例共享选择与读取互斥，原生通道同时协调另存与备份操作。
  static bool _pickingLocalFile = false;

  @override
  Future<LocalFile?> pickFile({
    required List<String> extensions,
    required int maxBytes,
  }) async {
    const mimeTypes = {
      'png': ['image/png'],
      'nyxcard': ['application/json', 'application/zip', 'application/octet-stream'],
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
        maxBytes > 0x7fffffff ||
        extensions.isEmpty ||
        extensions.any((extension) => !mimeTypes.containsKey(extension))) {
      throw ArgumentError('Invalid local document limits or extensions');
    }
    if (_pickingLocalFile) {
      throw const LocalDocumentException(LocalDocumentIssue.busy);
    }
    _pickingLocalFile = true;
    try {
      final response = await _channel.invokeMethod<Object?>('pickDocument', {
        'mimeTypes': {
          for (final extension in extensions) ...mimeTypes[extension]!,
        }.toList(),
        'maxBytes': maxBytes,
      });
      if (response == null || response == 'cancelled') return null;
      if (response is! Map) {
        throw const LocalDocumentException(LocalDocumentIssue.failed);
      }
      final name = response['name'];
      final bytes = response['bytes'];
      if (name is! String || !isLocalDocumentName(name) || bytes is! Uint8List) {
        throw const LocalDocumentException(LocalDocumentIssue.failed);
      }
      if (bytes.length > maxBytes) throw const LocalDocumentTooLarge();
      return (name: name, bytes: bytes);
    } on MissingPluginException {
      throw const LocalDocumentException(LocalDocumentIssue.unavailable);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') return null;
      if (error.code == 'too_large') throw const LocalDocumentTooLarge();
      throw LocalDocumentException(
        switch (error.code) {
          'unavailable' || 'channel-error' => LocalDocumentIssue.unavailable,
          'busy' => LocalDocumentIssue.busy,
          _ => LocalDocumentIssue.failed,
        },
        interrupted: _interruptedFromDetails(error.details),
      );
    } finally {
      _pickingLocalFile = false;
    }
  }

  @override
  Future<LocalDocumentSaveResult> saveDocument({
    required String suggestedName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final allowedExtension = switch (mimeType) {
      'application/json' =>
        suggestedName.endsWith('.json') ||
        suggestedName.endsWith('.jsonl') ||
        suggestedName.endsWith('.nyxcard'),
      'text/plain' => suggestedName.endsWith('.txt'),
      'text/markdown' => suggestedName.endsWith('.md'),
      'image/png' => suggestedName.endsWith('.png'),
      'application/octet-stream' => suggestedName.endsWith('.charx'),
      'application/zip' => suggestedName.endsWith('.nyxcard'),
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
      throw LocalDocumentSaveException(
        switch (error.code) {
          'unavailable' || 'channel-error' => LocalDocumentSaveIssue.unavailable,
          'busy' => LocalDocumentSaveIssue.busy,
          _ => LocalDocumentSaveIssue.failed,
        },
        recovery: _recoveryFromDetails(error.details),
        interrupted: _interruptedFromDetails(error.details),
      );
    }
  }

  @override
  Future<LocalDocumentSaveResult> saveBackup({
    required String sourcePath,
    required String suggestedName,
  }) => savePrivateDocument(
    sourcePath: sourcePath,
    suggestedName: suggestedName,
    mimeType: 'application/zip',
  );

  @override
  Future<LocalDocumentSaveResult> savePrivateDocument({
    required String sourcePath,
    required String suggestedName,
    required String mimeType,
  }) async {
    final allowedExtension = switch (mimeType) {
      'application/zip' => suggestedName.endsWith('.zip'),
      'application/json' => suggestedName.endsWith('.json'),
      _ => false,
    };
    if (!isLocalBackupPath(sourcePath) ||
        !isLocalDocumentName(suggestedName) ||
        !allowedExtension) {
      throw const BackupDocumentException(BackupDocumentIssue.failed);
    }
    final response = await _invokeBackup('savePrivateFile', {
      'sourcePath': sourcePath,
      'suggestedName': suggestedName,
      'mimeType': mimeType,
    });
    return switch (response) {
      'saved' => LocalDocumentSaveResult.saved,
      'cancelled' => LocalDocumentSaveResult.cancelled,
      _ => throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  @override
  Future<bool> pickBackup({required String destinationPath}) async {
    if (!isLocalBackupPath(destinationPath)) {
      throw const BackupDocumentException(BackupDocumentIssue.failed);
    }
    final response = await _invokeBackup('pickBackupFile', {
      'destinationPath': destinationPath,
    });
    return switch (response) {
      'picked' => true,
      'cancelled' => false,
      _ => throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  Future<Object?> _invokeBackup(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      throw const BackupDocumentException(BackupDocumentIssue.unavailable);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') {
        return 'cancelled';
      }
      throw BackupDocumentException(
        switch (error.code) {
          'unavailable' || 'channel-error' => BackupDocumentIssue.unavailable,
          'busy' => BackupDocumentIssue.busy,
          'too_large' => BackupDocumentIssue.tooLarge,
          _ => BackupDocumentIssue.failed,
        },
        recovery: _recoveryFromDetails(error.details),
        interrupted: _interruptedFromDetails(error.details),
      );
    }
  }
}
