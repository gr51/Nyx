// 编排全量备份的临时快照、平台文件选择、完整预览与可回滚分区恢复。
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_store.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/onboarding/data/repositories/local_onboarding_repository.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_preview.dart';
import '../../domain/backup_repository.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import '../services/backup_limits.dart';
import '../services/backup_worker.dart';

typedef BackupDirectoryProvider = Future<Directory> Function();

final class LocalBackupRepository implements BackupRepository {
  LocalBackupRepository({
    SecureValueStore secureStore = const FlutterSecureValueStore(),
    this._platform = const LocalBackupDocuments(),
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this._supportDirectory = getApplicationSupportDirectory,
    this._cacheDirectory = getTemporaryDirectory,
    this._onboarding = const LocalOnboardingRepository(),
  }) : _modelStore = ModelConfigurationStore(secureStore);

  final ModelConfigurationStore _modelStore;
  final BackupDocumentsPlatform _platform;
  final BackupDirectoryProvider _documentsDirectory;
  final BackupDirectoryProvider _supportDirectory;
  final BackupDirectoryProvider _cacheDirectory;
  final LocalOnboardingRepository _onboarding;
  Map<BackupSection, int> _skippedEntries = const {};
  @override
  Map<BackupSection, int> get skippedEntries => _skippedEntries;

  BackupManifest? _manifest;
  String? _stageRoot;
  String? _workspace;
  bool _busy = false;
  bool _disposed = false;
  bool _discardRequested = false;
  final Set<Directory> _failedExportWorkspaces = {};
  final Set<_LocalPreparedBackupExport> _preparedExports = {};

  @override
  Future<List<BackupSectionUsage>> measure() async {
    _begin();
    try {
      final paths = await _paths();
      final modelBytes = (await ModelBackupParticipant(
        _modelStore,
      ).snapshot()).length;
      final worker = await BackupWorkerClient.start(paths);
      try {
        return await worker.measure(modelBytes);
      } finally {
        await worker.close();
      }
    } catch (error) {
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  @override
  Future<PreparedBackupExport> prepareExport(
    Set<BackupSection> sections,
  ) async {
    _begin();
    Directory? workspace;
    BackupWorkerClient? worker;
    try {
      await _cleanupExports();
      if (sections.isEmpty) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      final paths = await _pathsSafely();
      _skippedEntries = const {};
      workspace = await _newWorkspace(paths, 'export');
      final modelBytes = sections.contains(BackupSection.models)
          ? await ModelBackupParticipant(_modelStore).snapshot()
          : null;
      worker = await BackupWorkerClient.start(paths);
      final createdAt = DateTime.now().toUtc();
      _skippedEntries = await worker.export(
        workspace.path,
        Set<BackupSection>.of(sections),
        modelBytes,
        createdAt,
      );
      await worker.close();
      worker = null;
      final prepared = _LocalPreparedBackupExport(
        workspace: workspace,
        archivePath: '${workspace.path}/backup.zip',
        suggestedName: _archiveName(createdAt),
        platform: _platform,
        onDiscarded: (prepared) {
          _preparedExports.remove(prepared);
        },
      );
      _preparedExports.add(prepared);
      workspace = null;
      return prepared;
    } catch (error) {
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      try {
        await worker?.close();
      } finally {
        if (workspace != null) {
          _failedExportWorkspaces.add(workspace);
        }
        try {
          await _cleanupFailedPreparations();
        } finally {
          await _finish();
        }
      }
    }
  }

  Future<void> _cleanupFailedPreparations() async {
    for (final workspace in List.of(_failedExportWorkspaces)) {
      try {
        await _deletePreparedWorkspace(workspace);
        _failedExportWorkspaces.remove(workspace);
      } catch (_) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
    }
  }

  @override
  Future<void> cleanupExports() async {
    if (_busy) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    // Cleanup is also available after dispose: the root lifecycle owner keeps
    // this repository until abandoned archives have actually been removed.
    _busy = true;
    try {
      await _cleanupExports();
    } finally {
      await _finish();
    }
  }

  Future<void> _cleanupExports() async {
    await _cleanupFailedPreparations();
    for (final prepared in List.of(_preparedExports)) {
      await prepared.discard();
      _preparedExports.remove(prepared);
    }
  }

  @override
  Future<BackupPreview?> pickAndPreview({void Function()? onPicked}) async {
    _begin();
    try {
      await _discardPreviewNow();
      final paths = await _paths();
      final workspace = await _newWorkspace(paths, 'preview');
      _workspace = workspace.path;
      final source = File('${workspace.path}/source.zip');
      final picked = await _platform.pick(destinationPath: source.path);
      if (!picked) {
        await _discardPreviewNow();
        return null;
      }
      if (await FileSystemEntity.type(source.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      onPicked?.call();
      final length = await source.length();
      if (length == 0) {
        throw const BackupFailure(BackupFailureKind.notBackup);
      }
      if (length > BackupLimits.archiveBytes) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      final worker = await BackupWorkerClient.start(paths);
      try {
        final manifest = await worker.extract(
          source.path,
          '${workspace.path}/stage',
        );
        _manifest = manifest;
        _stageRoot = '${workspace.path}/stage';
        _workspace = workspace.path;
        return BackupPreview(
          createdAt: manifest.createdAt,
          sections: [
            for (final section in manifest.sections)
              BackupSectionUsage(
                section: section.section,
                entryCount: section.entryCount,
                byteCount: section.byteCount,
              ),
          ],
          availableSections: {
            for (final section in manifest.sections) section.section,
          },
          containsRetiredCompatibility: manifest.containsRetiredCompatibility,
        );
      } finally {
        await worker.close();
      }
    } catch (error) {
      _manifest = null;
      _stageRoot = null;
      final workspace = _workspace;
      _workspace = null;
      if (workspace != null) {
        await _deleteTree(Directory(workspace));
      }
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  @override
  void discardPreview() {
    if (_busy) {
      _discardRequested = true;
    } else {
      unawaited(_discardPreviewNow());
    }
  }

  @override
  Future<bool> restore(Set<BackupSection> sections) async {
    _begin();
    final manifest = _manifest;
    final stageRoot = _stageRoot;
    final workspacePath = _workspace;
    if (manifest == null || stageRoot == null || workspacePath == null) {
      await _finish();
      return false;
    }
    final available = {
      for (final section in manifest.sections) section.section,
    };
    if (sections.isEmpty || !available.containsAll(sections)) {
      await _finish();
      return false;
    }
    BackupWorkerClient? worker;
    BackupCommit? modelCommit;
    var fileTransactionStarted = false;
    try {
      final paths = await _pathsSafely();
      worker = await BackupWorkerClient.start(paths);
      final selected = Set<BackupSection>.of(sections);
      // Validate every selected section and every referenced asset before the
      // first live rename. A validation error therefore leaves data untouched.
      await worker.validate(stageRoot, selected);
      ModelConfiguration? modelBackup;
      if (selected.contains(BackupSection.models)) {
        final bytes = await worker.readStagedModel(stageRoot);
        modelBackup = ModelConfigurationExchange.parseBackup(bytes);
      }
      final fileSections = selected
          .where((section) => section != BackupSection.models)
          .toSet();
      fileTransactionStarted = fileSections.isNotEmpty;
      await worker.publish(stageRoot, fileSections);
      if (modelBackup != null) {
        modelCommit = await ModelBackupParticipant(_modelStore)
            .replaceConfiguration(modelBackup);
      }
      await worker.finalize();
      await modelCommit?.finalizeCommit();
      _manifest = null;
      _stageRoot = null;
      _workspace = null;
      await _deleteTree(Directory(workspacePath));
      return true;
    } catch (error) {
      if (error is BackupCommitFailure) {
        modelCommit = error.commit;
      }
      var rollbackFailed = false;
      if (modelCommit != null) {
        try {
          await modelCommit.rollback();
        } catch (_) {
          rollbackFailed = true;
        }
      }
      if (fileTransactionStarted) {
        try {
          await worker?.rollback();
        } catch (_) {
          rollbackFailed = true;
        }
      }
      if (rollbackFailed) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
      if (error is BackupFailure) {
        rethrow;
      }
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await worker?.close();
      await _finish();
    }
  }

  /// The shell calls this after a successful restore and after rebuilding its
  /// in-memory objects. It never restores an incomplete onboarding marker.
  Future<void> markOnboardingComplete() => _onboarding.markCompleted();

  void dispose() {
    _disposed = true;
    if (_busy) {
      _discardRequested = true;
    } else {
      unawaited(_discardPreviewNow());
    }
  }

  Future<void> _finish() async {
    try {
      if (_discardRequested || _disposed) {
        _discardRequested = false;
        await _discardPreviewNow();
      }
    } finally {
      _busy = false;
    }
  }

  void _begin() {
    if (_disposed || _busy) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    _busy = true;
  }

  Future<BackupPaths> _paths() async {
    final documents = await _canonicalDirectory(_documentsDirectory);
    final support = await _canonicalDirectory(_supportDirectory);
    final cache = await _canonicalDirectory(_cacheDirectory);
    return BackupPaths(
      documents: documents.path,
      support: support.path,
      cache: cache.path,
    );
  }

  Future<BackupPaths> _pathsSafely() async {
    try {
      return await _paths();
    } catch (error) {
      throw _classify(error, fallback: BackupFailureKind.storage);
    }
  }

  static Future<Directory> _canonicalDirectory(
    BackupDirectoryProvider provider,
  ) async {
    final directory = Directory((await provider()).absolute.path);
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      await directory.create(recursive: true);
    } else if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid application directory');
    }
    return Directory(await directory.resolveSymbolicLinks());
  }

  static Future<Directory> _newWorkspace(
    BackupPaths paths,
    String purpose,
  ) async {
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final root = Directory('${paths.cache}/nyx-backup-$purpose-$nonce');
    await root.create();
    return root;
  }

  Future<void> _discardPreviewNow() async {
    final workspace = _workspace;
    _manifest = null;
    _stageRoot = null;
    _workspace = null;
    if (workspace != null) {
      await _deleteTree(Directory(workspace));
    }
  }

  static Future<void> _deleteTree(Directory directory) async {
    try {
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.directory) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException {
      // Cache cleanup can be retried by the next operation.
    }
  }

  static Future<void> _deletePreparedWorkspace(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.directory) {
      await directory.delete(recursive: true);
    }
  }

  static String _archiveName(DateTime utc) {
    String two(int value) => value.toString().padLeft(2, '0');
    return 'nyx-backup-${utc.year}${two(utc.month)}${two(utc.day)}-'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}.zip';
  }

  static BackupFailure _classify(
    Object error, {
    required BackupFailureKind fallback,
  }) {
    if (error is BackupFailure) {
      return error;
    }
    if (error is BackupDocumentException) {
      return BackupFailure(switch (error.issue) {
        BackupDocumentIssue.unavailable => BackupFailureKind.unavailable,
        BackupDocumentIssue.busy => BackupFailureKind.busy,
        BackupDocumentIssue.tooLarge => BackupFailureKind.limitExceeded,
        BackupDocumentIssue.failed => BackupFailureKind.storage,
      });
    }
    return BackupFailure(fallback);
  }
}

final class _LocalPreparedBackupExport implements PreparedBackupExport {
  _LocalPreparedBackupExport({
    required this.workspace,
    required this.archivePath,
    required this.suggestedName,
    required this.platform,
    required this.onDiscarded,
  });

  final Directory workspace;
  final String archivePath;
  final String suggestedName;
  final BackupDocumentsPlatform platform;
  final void Function(_LocalPreparedBackupExport) onDiscarded;
  bool _done = false;
  bool _saving = false;
  Future<void>? _discarding;

  @override
  Future<BackupExportOutcome> save() async {
    if (_done || _saving || _discarding != null) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    _saving = true;
    try {
      final outcome = await platform.save(
        sourcePath: archivePath,
        suggestedName: suggestedName,
      );
      return switch (outcome) {
        LocalDocumentSaveResult.saved => BackupExportOutcome.saved,
        LocalDocumentSaveResult.cancelled => BackupExportOutcome.cancelled,
      };
    } catch (error) {
      throw LocalBackupRepository._classify(
        error,
        fallback: BackupFailureKind.storage,
      );
    } finally {
      _saving = false;
    }
  }

  @override
  Future<void> discard() {
    if (_done) {
      return Future<void>.value();
    }
    if (_saving) {
      return Future<void>.error(const BackupFailure(BackupFailureKind.busy));
    }
    return _discarding ??= Future<void>.microtask(() async {
      try {
        await LocalBackupRepository._deletePreparedWorkspace(workspace);
        _done = true;
        onDiscarded(this);
      } catch (_) {
        throw const BackupFailure(BackupFailureKind.storage);
      } finally {
        _discarding = null;
      }
    });
  }
}
