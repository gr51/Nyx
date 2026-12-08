// 实现 Android 本地文档端口，集中限量读取、系统另存与备份 staging 通道映射。
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;

import 'document_file_policy.dart';
import 'generated/local_documents.g.dart' as pigeon;
import 'local_document_port.dart';

final class AndroidLocalDocumentAdapter
    implements LocalDocumentPort, LocalPrivateDocumentPort {
  const AndroidLocalDocumentAdapter();

  static final _hostApi = pigeon.NyxLocalDocumentsHostApi();
  static final _operationPrefix = (() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  })();
  static int _operationSequence = 0;

  // 公共端口不携带会话身份，每次应用级操作仍需唯一身份并核对完整回显。
  static Future<pigeon.LocalDocumentTransferResult> _invokeTransfer(
    Future<pigeon.LocalDocumentTransferResult> Function(
      pigeon.LocalDocumentRequestScope scope,
    )
    invoke, {
    bool expectsFile = false,
  }) async {
    final scope = pigeon.LocalDocumentRequestScope(
      operationId: 'documents:$_operationPrefix:${++_operationSequence}',
    );
    final pigeon.LocalDocumentTransferResult result;
    try {
      result = await invoke(scope);
    } catch (error) {
      if (error is PlatformException || error is MissingPluginException) {
        rethrow;
      }
      // 畸形通道回复的解码错误仍按业务失败处理，不向上泄漏平台细节。
      throw PlatformException(code: 'invalid-response');
    }
    final completed =
        result.outcome == pigeon.LocalDocumentTransferOutcome.completed;
    final failed = result.outcome == pigeon.LocalDocumentTransferOutcome.failed;
    if (result.scope != scope ||
        failed != (result.failure != null) ||
        (result.file != null) != (completed && expectsFile)) {
      throw PlatformException(code: 'invalid-response');
    }
    final failure = result.failure;
    if (failure != null) {
      throw PlatformException(
        code: switch (failure.code) {
          pigeon.LocalDocumentFailureCode.unavailable => 'unavailable',
          pigeon.LocalDocumentFailureCode.busy => 'busy',
          pigeon.LocalDocumentFailureCode.invalidInput => 'invalid-input',
          pigeon.LocalDocumentFailureCode.tooLarge => 'too_large',
          pigeon.LocalDocumentFailureCode.failed => 'failed',
        },
        details: {
          'interrupted': failure.interrupted,
          if (failure.recovery ==
              pigeon.LocalDocumentRecoveryAction.reviewDestination)
            'recovery': 'review_destination',
        },
      );
    }
    return result;
  }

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
    int? maxBytes,
  }) async {
    const mimeTypes = {
      'png': ['image/png'],
      'nyxcard': [
        'application/json',
        'application/zip',
        'application/octet-stream',
      ],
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
      'gif': ['image/gif'],
    };
    if ((maxBytes != null && maxBytes <= 0) ||
        extensions.isEmpty ||
        extensions.any((extension) => !mimeTypes.containsKey(extension))) {
      throw ArgumentError('Invalid local document limits or extensions');
    }
    if (_pickingLocalFile) {
      throw const LocalDocumentException(LocalDocumentIssue.busy);
    }
    _pickingLocalFile = true;
    try {
      final response = await _invokeTransfer(
        (scope) => _hostApi.pickDocument(
          scope,
          pigeon.LocalDocumentPickRequest(
            mimeTypes: {
              for (final extension in extensions) ...mimeTypes[extension]!,
            }.toList(),
            maxBytes: maxBytes,
          ),
        ),
        expectsFile: true,
      );
      if (response.outcome == pigeon.LocalDocumentTransferOutcome.cancelled) {
        return null;
      }
      final file = response.file!;
      final name = file.name;
      final bytes = file.bytes;
      if (!isLocalDocumentName(name)) {
        throw const LocalDocumentException(LocalDocumentIssue.failed);
      }
      final lowerName = name.toLowerCase();
      if (!extensions.any((extension) => lowerName.endsWith('.$extension'))) {
        throw const LocalDocumentException(LocalDocumentIssue.failed);
      }
      if (bytes.isEmpty) {
        throw const LocalDocumentException(LocalDocumentIssue.failed);
      }
      if (maxBytes != null && bytes.length > maxBytes) {
        throw const LocalDocumentTooLarge();
      }
      return (name: name, bytes: bytes);
    } on MissingPluginException {
      throw const LocalDocumentException(LocalDocumentIssue.unavailable);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') return null;
      if (error.code == 'too_large') throw const LocalDocumentTooLarge();
      throw LocalDocumentException(switch (error.code) {
        'unavailable' || 'channel-error' => LocalDocumentIssue.unavailable,
        'busy' => LocalDocumentIssue.busy,
        _ => LocalDocumentIssue.failed,
      }, interrupted: _interruptedFromDetails(error.details));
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
      final result = await _invokeTransfer(
        (scope) => _hostApi.exportDocument(
          scope,
          pigeon.LocalDocumentSaveRequest(
            suggestedName: suggestedName,
            mimeType: mimeType,
            bytes: bytes,
          ),
        ),
      );
      return switch (result.outcome) {
        pigeon.LocalDocumentTransferOutcome.completed =>
          LocalDocumentSaveResult.saved,
        pigeon.LocalDocumentTransferOutcome.cancelled =>
          LocalDocumentSaveResult.cancelled,
        pigeon.LocalDocumentTransferOutcome.failed =>
          throw const LocalDocumentSaveException(LocalDocumentSaveIssue.failed),
      };
    } on MissingPluginException {
      throw const LocalDocumentSaveException(
        LocalDocumentSaveIssue.unavailable,
      );
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') {
        return LocalDocumentSaveResult.cancelled;
      }
      throw LocalDocumentSaveException(
        switch (error.code) {
          'unavailable' ||
          'channel-error' => LocalDocumentSaveIssue.unavailable,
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
    final response = await _invokeBackup(
      (scope) => _hostApi.exportPrivateDocument(
        scope,
        pigeon.LocalDocumentPrivateExportRequest(
          sourcePath: sourcePath,
          suggestedName: suggestedName,
          mimeType: mimeType,
        ),
      ),
    );
    return switch (response) {
      pigeon.LocalDocumentTransferOutcome.completed =>
        LocalDocumentSaveResult.saved,
      pigeon.LocalDocumentTransferOutcome.cancelled =>
        LocalDocumentSaveResult.cancelled,
      pigeon.LocalDocumentTransferOutcome.failed =>
        throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  @override
  Future<bool> pickBackup({required String destinationPath}) async {
    if (!isLocalBackupPath(destinationPath)) {
      throw const BackupDocumentException(BackupDocumentIssue.failed);
    }
    final response = await _invokeBackup(
      (scope) => _hostApi.importBackup(
        scope,
        pigeon.LocalDocumentBackupImportRequest(
          destinationPath: destinationPath,
        ),
      ),
    );
    return switch (response) {
      pigeon.LocalDocumentTransferOutcome.completed => true,
      pigeon.LocalDocumentTransferOutcome.cancelled => false,
      pigeon.LocalDocumentTransferOutcome.failed =>
        throw const BackupDocumentException(BackupDocumentIssue.failed),
    };
  }

  Future<pigeon.LocalDocumentTransferOutcome> _invokeBackup(
    Future<pigeon.LocalDocumentTransferResult> Function(
      pigeon.LocalDocumentRequestScope scope,
    )
    invoke,
  ) async {
    try {
      return (await _invokeTransfer(invoke)).outcome;
    } on MissingPluginException {
      throw const BackupDocumentException(BackupDocumentIssue.unavailable);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled' || error.code == 'canceled') {
        return pigeon.LocalDocumentTransferOutcome.cancelled;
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
