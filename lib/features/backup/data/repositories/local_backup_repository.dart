// 编排全量备份的临时快照、平台文件选择、完整预览与可回滚分区恢复。
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_store.dart';
import 'package:nyx/features/onboarding/data/repositories/local_onboarding_repository.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_preview.dart';
import '../../domain/backup_repository.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import '../../domain/restore_diagnosis.dart';
import '../services/backup_limits.dart';
import '../services/backup_worker.dart';
import '../services/restore_history_store.dart';
import '../services/restore_journal.dart';
import 'restore_stage_copy.dart';

typedef BackupDirectoryProvider = Future<Directory> Function();

final class LocalBackupRepository
    implements BackupRepository, RestoreDiagnosticsSource {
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
  static const _history = RestoreHistoryStore();
  Map<BackupSection, int> _skippedEntries = const {};
  @override
  Map<BackupSection, int> get skippedEntries => _skippedEntries;

  BackupManifest? _manifest;
  String? _stageRoot;
  String? _workspace;
  bool _busy = false;
  bool _disposed = false;
  bool _discardRequested = false;
  BackupRecoveryPending? _pendingRollback;
  _RestoreAttempt? _startupRecovery;
  final Map<Directory, BackupWorkerClient?> _failedExportWorkspaces = {};
  BackupWorkerClient? _measurementWorker;
  final Set<_LocalPreparedBackupExport> _preparedExports = {};

  @override
  Future<List<BackupSectionUsage>> measure() async {
    _begin();
    try {
      await _closeMeasurementWorker();
      final paths = await _paths();
      final modelBytes = (await ModelBackupParticipant(
        _modelStore,
      ).snapshot()).length;
      final worker = await BackupWorkerClient.start(paths);
      _measurementWorker = worker;
      try {
        return await worker.measure(modelBytes);
      } finally {
        await _closeMeasurementWorker();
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
      if (workspace != null) _failedExportWorkspaces[workspace] = worker;
      try {
        await _cleanupFailedPreparations();
      } finally {
        await _finish();
      }
    }
  }

  Future<void> _closeMeasurementWorker() async {
    final worker = _measurementWorker;
    if (worker == null) return;
    // 关闭成功后才释放所有权；失败时仅保留用于关闭重试，不复用到导出或恢复。
    try {
      await worker.close();
      _measurementWorker = null;
    } catch (error) {
      throw _classify(error, fallback: BackupFailureKind.storage);
    }
  }

  Future<void> _cleanupFailedPreparations() async {
    for (final workspace in List.of(_failedExportWorkspaces.keys)) {
      try {
        final worker = _failedExportWorkspaces[workspace];
        if (worker != null) {
          await worker.close();
          _failedExportWorkspaces[workspace] = null;
        }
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
    // 测量快照由其 worker 自管，不混入导出 workspace 配对；释放仓库前也须关闭。
    await _closeMeasurementWorker();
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
      if (!await _discardPreviewNow()) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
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
      final workspace = _workspace;
      if (workspace == null) {
        _stageRoot = null;
      } else if (await _deleteTree(Directory(workspace))) {
        _stageRoot = null;
        _workspace = null;
      }
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  @override
  void discardPreview() {
    if (_busy || _pendingRollback != null) {
      _discardRequested = true;
    } else {
      unawaited(_discardPreviewNow().then<void>((_) {}));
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
    final selected = Set<BackupSection>.of(sections);
    if (selected.isEmpty || !available.containsAll(selected)) {
      await _finish();
      return false;
    }
    final attempt = _RestoreAttempt();
    Directory? support;
    var beginAttempted = false;
    try {
      _requireRestoreReplayAvailable();
      final paths = await _pathsSafely();
      support = Directory(paths.support);
      beginAttempted = true;
      final journal = await RestoreJournal.begin(support, selected);
      attempt.journal = journal;
      attempt.confirmDirection(committed: false);
      final modelBackup = await copySelectedRestoreStage(
        source: Directory(stageRoot),
        destination: journal.stage,
        manifest: manifest,
        sections: journal.sections,
      );
      final worker = await BackupWorkerClient.start(paths);
      attempt.worker = worker;
      await worker.validate(journal.stage.path, journal.sections);
      final models = ModelBackupParticipant(_modelStore);
      await worker.publishRecoverable(journal);
      if (modelBackup != null) {
        await models.publishRecoverable(modelBackup, journal.id);
      }
      attempt.directionConfirmed = false;
      await journal.decide(RestoreJournalPhase.committed);
      attempt.confirmDirection(committed: true);
      await _recoverRestore(support, attempt);
      await _recordOutcome(support, attempt, RestoreOutcome.restored);
      await _discardPreviewNow();
      return true;
    } catch (error) {
      if (beginAttempted) {
        final recoverySupport = support!;
        try {
          await _recoverRestore(recoverySupport, attempt);
        } catch (_) {
          await _recordOutcome(
            recoverySupport, attempt, RestoreOutcome.interrupted,
            fallback: selected,
          );
          late final BackupRecoveryPending pending;
          Future<void> retry() =>
              _retryRecovery(pending, recoverySupport, attempt);
          bool canRetry() => BackupWorkerClient.restoreReplayAvailable;
          pending = attempt.directionConfirmed && attempt.committed
              ? BackupCommitPending(retry, retryAvailable: canRetry)
              : BackupRollbackPending(
                  retry,
                  retryAvailable: canRetry,
                  committedState: () => attempt.committed,
                  commitStateConfirmed: () => attempt.directionConfirmed,
                );
          _pendingRollback = pending;
          throw pending;
        }
        await _recordOutcome(
          recoverySupport,
          attempt,
          attempt.committed ? RestoreOutcome.restored : RestoreOutcome.rolledBack,
          fallback: selected,
        );
        if (attempt.committed) {
          await _discardPreviewNow();
          return true;
        }
      }
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  /// 在应用装配写入者前运行，失败时由启动入口保持隔离并提供重试。
  /// 运行期调用方须先冻结写入者；返回遗留事务是否为已提交方向。
  @override
  Future<bool> recoverInterruptedRestore() async {
    _begin();
    final attempt = _startupRecovery ??= _RestoreAttempt();
    Directory? support;
    try {
      support = await _canonicalDirectory(_supportDirectory);
      await _recoverRestore(support, attempt);
      _startupRecovery = null;
      if (attempt.journal != null) {
        await _recordOutcome(
          support,
          attempt,
          attempt.committed ? RestoreOutcome.restored : RestoreOutcome.rolledBack,
        );
      }
      return attempt.committed;
    } catch (error) {
      if (support != null && attempt.journal != null) {
        await _recordOutcome(support, attempt, RestoreOutcome.interrupted);
      }
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  /// 只读汇总最近恢复记录与磁盘上的遗留事务，不取恢复占用、不清理任何目录。
  @override
  Future<RestoreDiagnosis> diagnoseRestore() async {
    final support = await _canonicalDirectory(_supportDirectory);
    RestoreRecord? last;
    var historyUnreadable = false;
    try {
      last = await _history.read(support);
    } catch (_) {
      historyUnreadable = true;
    }
    PendingRestore? pending;
    var journalUnreadable = false;
    try {
      final journal = await RestoreJournal.inspect(support);
      if (journal != null) {
        pending = PendingRestore(
          stage: switch (journal.phase) {
            RestoreJournalPhase.publishing => PendingRestoreStage.rollback,
            RestoreJournalPhase.committed => PendingRestoreStage.cleanup,
            RestoreJournalPhase.rolledBack => PendingRestoreStage.rollbackCleanup,
          },
          sections: journal.sections,
          updatedAt: journal.updatedAt,
        );
      }
    } catch (_) {
      journalUnreadable = true;
    }
    return RestoreDiagnosis(
      lastRestore: last,
      pending: pending,
      journalUnreadable: journalUnreadable,
      historyUnreadable: historyUnreadable,
    );
  }

  /// 诊断记录失败不影响恢复结果本身。
  Future<void> _recordOutcome(
    Directory support,
    _RestoreAttempt attempt,
    RestoreOutcome outcome, {
    Set<BackupSection>? fallback,
  }) async {
    final sections = attempt.journal?.sections ?? fallback;
    if (sections == null) return;
    try {
      await _history.write(
        support,
        RestoreRecord(
          at: DateTime.now().toUtc(),
          outcome: outcome,
          sections: sections,
        ),
      );
    } catch (_) {
      // 历史只用于诊断展示，写入失败保留上一条记录。
    }
  }

  Future<void> _recoverRestore(Directory support, _RestoreAttempt attempt) async {
    _requireRestoreReplayAvailable();
    // 必须读回持久决议：写入回执异常时，旧句柄可能仍显示 publishing。
    final journal = await RestoreJournal.scan(support);
    final previous = attempt.journal;
    if (journal == null) {
      await attempt.closeWorker();
      if (previous == null) {
        attempt.confirmDirection(committed: false);
        return;
      }
      if (attempt.cleanupStarted) {
        await previous.cleanup();
        return;
      }
      throw const BackupFailure(BackupFailureKind.storage);
    }
    if (previous != null && journal.id != previous.id ||
        attempt.committed && journal.phase != RestoreJournalPhase.committed) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    attempt.journal = journal;
    attempt.confirmDirection(
      committed: journal.phase == RestoreJournalPhase.committed,
    );
    await attempt.closeWorker();

    final models = ModelBackupParticipant(_modelStore);
    final hasModels = journal.sections.contains(BackupSection.models);
    if (journal.phase == RestoreJournalPhase.publishing) {
      if (hasModels) await models.recoverRollback(journal.id);
      await _replayRestore(journal, attempt, committed: false);
      await journal.decide(RestoreJournalPhase.rolledBack);
    } else if (journal.phase == RestoreJournalPhase.committed) {
      await _replayRestore(journal, attempt, committed: true);
    }
    if (hasModels) await models.finalizeRecovery(journal.id);
    attempt.cleanupStarted = true;
    await journal.cleanup();
  }

  Future<void> _replayRestore(
    RestoreJournal journal,
    _RestoreAttempt attempt, {
    required bool committed,
  }) async {
    final paths = await _pathsSafely();
    _requireRestoreReplayAvailable();
    final worker = await BackupWorkerClient.start(paths);
    attempt.worker = worker;
    try {
      await worker.replayRestore(journal, committed: committed);
    } finally {
      await attempt.closeWorker();
    }
  }

  static void _requireRestoreReplayAvailable() {
    if (!BackupWorkerClient.restoreReplayAvailable) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
  }

  Future<void> _retryRecovery(
    BackupRecoveryPending pending,
    Directory support,
    _RestoreAttempt attempt,
  ) async {
    if (!identical(_pendingRollback, pending)) return;
    _requireRestoreReplayAvailable();
    if (_busy) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    _busy = true;
    try {
      await _recoverRestore(support, attempt);
      await _recordOutcome(
        support,
        attempt,
        attempt.committed ? RestoreOutcome.restored : RestoreOutcome.rolledBack,
      );
      if (attempt.committed) await _discardPreviewNow();
      _pendingRollback = null;
    } catch (error) {
      await _recordOutcome(support, attempt, RestoreOutcome.interrupted);
      throw _classify(error, fallback: BackupFailureKind.storage);
    } finally {
      await _finish();
    }
  }

  /// The shell calls this after a successful restore and after rebuilding its
  /// in-memory objects. It never restores an incomplete onboarding marker.
  Future<void> markOnboardingComplete() => _onboarding.markCompleted();

  void dispose() {
    _disposed = true;
    discardPreview();
  }

  Future<void> _finish() async {
    try {
      if (_pendingRollback == null && (_discardRequested || _disposed)) {
        _discardRequested = false;
        await _discardPreviewNow();
      }
    } finally {
      _busy = false;
    }
  }

  void _begin() {
    if (_disposed || _busy || _pendingRollback != null) {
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

  Future<bool> _discardPreviewNow() async {
    _manifest = null;
    final workspace = _workspace;
    if (workspace != null && !await _deleteTree(Directory(workspace))) {
      return false;
    }
    _stageRoot = null;
    _workspace = null;
    return true;
  }

  static Future<bool> _deleteTree(Directory directory) async {
    try {
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.directory) {
        await directory.delete(recursive: true);
      } else if (type != FileSystemEntityType.notFound) {
        throw const FileSystemException('Invalid backup workspace entity');
      }
      return true;
    } on FileSystemException {
      // 保留调用方的 workspace 引用，由下一次预览操作重试清理。
      return false;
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

final class _RestoreAttempt {
  BackupWorkerClient? worker;
  RestoreJournal? journal;
  bool committed = false;
  bool directionConfirmed = false;
  bool cleanupStarted = false;

  void confirmDirection({required bool committed}) {
    this.committed = committed;
    directionConfirmed = true;
  }

  Future<void> closeWorker() async {
    await worker?.close();
    worker = null;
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
