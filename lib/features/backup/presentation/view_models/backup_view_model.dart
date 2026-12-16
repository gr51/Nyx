// 管理全量备份的阶段、占用、预览、失败分类及恢复前后的应用静默与重建。
import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_preview.dart';
import '../../domain/backup_repository.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import '../../domain/restore_diagnosis.dart';
import '../../domain/services/backup_lifecycle_coordinator.dart';

enum BackupPhase {
  idle,
  measuring,
  exporting,
  picking,
  previewing,
  restoring,
}

/// Root-owned lease: resumes snapshot owners, or only new owners after replacement.
typedef BackupWriteLease = BackupWriterLease;

final class BackupViewModel extends ChangeNotifier {
  /// [_quiesce] stops all writers and returns an idempotent release lease.
  /// [_onResume] is an idempotent, shell-wide fallback safe after partial
  /// _quiesce or repeated lease release failures.
  /// Dart 3.14 exposes these named arguments as repository, quiesce, onResume
  /// and onRestored. The root retains the operation Future through disposal,
  /// then recovers its registry and export cleanup before discarding either.
  BackupViewModel({
    required this._repository,
    required this._quiesce,
    required this._onResume,
    required this._onRestored,
  });

  final BackupRepository _repository;
  final Future<BackupWriteLease> Function() _quiesce;
  final Future<void> Function() _onResume;
  final Future<void> Function() _onRestored;
  List<BackupSectionUsage> _usage = const [];
  BackupPreview? _preview;
  BackupFailure? _failure;
  BackupPhase _phase = BackupPhase.idle;
  bool _busy = false;
  bool _disposed = false;
  bool _restoreCommitted = false;
  bool _replacementRetired = false;
  bool _restoreInProgress = false;
  bool _rebuildFailed = false;
  bool _rebuildCompleted = false;
  bool _resumeFailed = false;
  bool _discardAfterOperation = false;
  Future<void> Function()? _pendingResume;
  BackupWriteLease? _heldWriteLease;
  BackupRecoveryPending? _pendingRollback;
  PreparedBackupExport? _pendingExportCleanup;
  bool _exportCleanupPending = false;

  List<BackupSectionUsage> get usage => _usage;
  BackupPreview? get preview => _preview;
  BackupFailure? get failure => _failure;
  BackupPhase get phase => _phase;
  bool get busy => _busy;
  bool get restoreCommitted => _restoreCommitted;
  bool get rebuildFailed => _rebuildFailed;
  bool get rollbackPending => _pendingRollback != null;
  bool get commitDirectionUnknown =>
      _pendingRollback != null && !_pendingRollback!.commitDirectionConfirmed;
  bool get commitCleanupPending =>
      _pendingRollback?.commitDirectionConfirmed == true &&
      _pendingRollback!.committed;
  bool get canRetryRecovery => _pendingRollback?.canRetry ?? false;
  bool get resumeFailed => _resumeFailed;
  bool get exportCleanupFailed => _exportCleanupPending;
  bool get canClose =>
      !_busy &&
      !rollbackPending &&
      !_rebuildFailed &&
      !_resumeFailed &&
      !exportCleanupFailed;
  Map<BackupSection, int> get skippedEntries => _repository.skippedEntries;

  /// 仓库支持只读诊断时提供；诊断页据此读取磁盘上的恢复状态。
  RestoreDiagnosticsSource? get restoreDiagnostics =>
      _repository is RestoreDiagnosticsSource
      ? _repository as RestoreDiagnosticsSource
      : null;

  /// 重放磁盘上遗留的恢复事务：先冻结写入者，已提交方向按恢复成功重建应用。
  /// 本次会话内已有待重试的恢复时走 [retryRollback]。
  Future<bool> retryInterruptedRestore() async {
    if (rollbackPending) return retryRollback();
    final source = restoreDiagnostics;
    if (source == null || _restoreCommitted || _resumeFailed) return false;
    if (!_enter(BackupPhase.restoring)) return false;
    _restoreInProgress = true;
    var committed = false;
    try {
      _heldWriteLease = await _quiesce();
      committed = await source.recoverInterruptedRestore();
      if (committed) {
        _markRestoreCommitted();
        return await _finishCommittedRestore();
      }
      return true;
    } catch (error) {
      _failure = _mapFailure(error);
      return false;
    } finally {
      if (!committed) await _resumeAfterRestore(_heldWriteLease);
      _restoreInProgress = false;
      _leave();
    }
  }

  Future<void> loadUsage() async {
    if (_restoreCommitted) {
      return;
    }
    if (!_enter(BackupPhase.measuring)) {
      return;
    }
    BackupWriteLease? snapshotLease;
    try {
      snapshotLease = await _quiesce();
      _usage = await _repository.measure();
    } catch (error) {
      _failure = _mapFailure(error);
      if (snapshotLease == null) {
        // Quiesce can pause writers before failing to return its lease.
        await _resumeAfterRestore(null);
      }
    } finally {
      if (snapshotLease != null) {
        try {
          await _releaseSnapshotLease(snapshotLease);
        } catch (error) {
          _failure = _mapFailure(error);
        }
      }
      _leave();
    }
  }

  Future<BackupExportOutcome> export(Set<BackupSection> sections) async {
    if (_restoreCommitted) {
      return BackupExportOutcome.failed;
    }
    if (!_enter(BackupPhase.exporting)) {
      return BackupExportOutcome.failed;
    }
    PreparedBackupExport? prepared;
    BackupWriteLease? snapshotLease;
    try {
      snapshotLease = await _quiesce();
      try {
        prepared = await _repository.prepareExport(
          Set<BackupSection>.of(sections),
        );
      } finally {
        await _releaseSnapshotLease(snapshotLease);
      }
      _notify();
      if (_disposed) {
        return BackupExportOutcome.cancelled;
      }
      return await prepared.save();
    } catch (error) {
      _failure = _mapFailure(error);
      if (snapshotLease == null) {
        // Quiesce may fail after synchronously freezing some owners, before
        // returning its lease. Ask the shell's idempotent recovery hook.
        await _resumeAfterRestore(null);
      }
      return BackupExportOutcome.failed;
    } finally {
      if (prepared != null) {
        try {
          await prepared.discard();
          _pendingExportCleanup = null;
          _exportCleanupPending = false;
        } catch (_) {
          _pendingExportCleanup = prepared;
          _exportCleanupPending = true;
          _failure = const BackupFailure(BackupFailureKind.storage);
        }
      } else {
        try {
          await _repository.cleanupExports();
        } catch (_) {
          _exportCleanupPending = true;
          _failure = const BackupFailure(BackupFailureKind.storage);
        }
      }
      _leave();
    }
  }

  Future<bool> retryExportCleanup() async {
    final pending = _pendingExportCleanup;
    if (_restoreCommitted) {
      return false;
    }
    if (!_exportCleanupPending ||
        !_enter(BackupPhase.exporting, allowCleanupRecovery: true)) {
      return false;
    }
    try {
      await pending?.discard();
      await _repository.cleanupExports();
      _pendingExportCleanup = null;
      _exportCleanupPending = false;
      _failure = null;
      return true;
    } catch (_) {
      _failure = const BackupFailure(BackupFailureKind.storage);
      return false;
    } finally {
      _leave();
    }
  }

  Future<void> _releaseSnapshotLease(BackupWriteLease lease) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await lease.release();
        _heldWriteLease = null;
        _resumeFailed = false;
        _pendingResume = null;
        return;
      } catch (error) {
        lastError = error;
      }
    }
    _heldWriteLease = lease;
    _pendingResume = lease.release;
    _resumeFailed = true;
    throw lastError ?? const BackupFailure(BackupFailureKind.storage);
  }

  Future<bool> pickRestore() async {
    if (_restoreCommitted) {
      return false;
    }
    if (!_enter(BackupPhase.picking)) {
      return false;
    }
    try {
      final result = await _repository.pickAndPreview(onPicked: () {
        _phase = BackupPhase.previewing;
        _notify();
      });
      _preview = result;
      return result != null;
    } catch (error) {
      _preview = null;
      _failure = _mapFailure(error);
      return false;
    } finally {
      _leave();
    }
  }

  void discardPreview() {
    if (_disposed ||
        _restoreCommitted ||
        rollbackPending ||
        _resumeFailed ||
        _exportCleanupPending) {
      return;
    }
    if (_busy) {
      _failure = const BackupFailure(BackupFailureKind.busy);
      _notify();
      return;
    }
    _preview = null;
    _repository.discardPreview();
    _notify();
  }

  /// 返回已确认的提交结果；页面仍须等待存储收尾与应用重建完成。
  Future<bool> restore(Set<BackupSection> sections) async {
    if (_restoreCommitted || rollbackPending) {
      return false;
    }
    if (_restoreInProgress || _resumeFailed) {
      _failure = const BackupFailure(BackupFailureKind.storage);
      _notify();
      return false;
    }
    final current = _preview;
    if (current == null ||
        sections.isEmpty ||
        !current.availableSections.containsAll(sections)) {
      _failure = const BackupFailure(BackupFailureKind.corrupted);
      _notify();
      return false;
    }
    if (!_enter(BackupPhase.restoring)) {
      return false;
    }
    _restoreInProgress = true;
    var committed = false;
    try {
      _heldWriteLease = await _quiesce();
      committed = await _repository.restore(Set<BackupSection>.of(sections));
      if (!committed) {
        _failure = const BackupFailure(BackupFailureKind.corrupted);
      } else {
        _markRestoreCommitted();
        await _finishCommittedRestore();
      }
    } on BackupRecoveryPending catch (pending) {
      _pendingRollback = pending;
      final lease = _heldWriteLease;
      if (lease is BackupRestoreLease) lease.holdForRollback(pending);
      _observeRecoveryDirection(pending);
    } catch (error) {
      _failure = _mapFailure(error);
    } finally {
      if (!committed && !rollbackPending) {
        await _resumeAfterRestore(_heldWriteLease);
      }
      _restoreInProgress = false;
      _leave();
    }
    return _restoreCommitted;
  }

  void _markRestoreCommitted() {
    _restoreCommitted = true;
    _preview = null;
    _usage = const [];
  }

  void _retireReplacement() {
    if (_replacementRetired) return;
    _heldWriteLease?.commitReplacement();
    _replacementRetired = true;
  }

  /// 只有确认的提交决议才能退休旧所有者；失败仍保留存储恢复入口。
  void _observeRecoveryDirection(BackupRecoveryPending pending) {
    if (!pending.commitDirectionConfirmed || !pending.committed) return;
    _markRestoreCommitted();
    try {
      _retireReplacement();
    } catch (_) {
      // 存储重试继续可用；成功后通过重建重试完成剩余退休。
    }
  }

  Future<bool> retryRollback() async {
    final pending = _pendingRollback;
    if (pending == null ||
        !pending.canRetry ||
        !_enter(
          BackupPhase.restoring,
          allowRollbackRecovery: true,
          allowCommittedRecovery: true,
        )) {
      return false;
    }
    try {
      final lease = _heldWriteLease;
      if (lease is BackupRestoreLease) {
        await lease.retryRollback();
      } else {
        await pending.retry();
      }
      if (!pending.commitDirectionConfirmed) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
      _pendingRollback = null;
      if (pending.committed) {
        _markRestoreCommitted();
        return await _finishCommittedRestore();
      }
      await _resumeAfterRestore(lease);
      return !_resumeFailed;
    } catch (error) {
      _observeRecoveryDirection(pending);
      _failure = _mapFailure(error);
      return false;
    } finally {
      _leave();
    }
  }

  /// Rebuilds shell state after a committed restore without publishing again.
  Future<bool> retryRebuild() async {
    if (!_rebuildFailed ||
        !_restoreCommitted ||
        !_enter(BackupPhase.restoring, allowCommittedRecovery: true)) {
      return false;
    }
    try {
      return await _finishCommittedRestore();
    } finally {
      _leave();
    }
  }

  /// 依序完成退休、重建和解冻；重试从第一个未完成的步骤继续。
  Future<bool> _finishCommittedRestore() async {
    try {
      _retireReplacement();
      if (!_rebuildCompleted) {
        await _onRestored();
        _rebuildCompleted = true;
      }
      await _releaseHeldWrites();
      _rebuildFailed = false;
      _failure = null;
      return true;
    } catch (_) {
      _rebuildFailed = true;
      _failure = const BackupFailure(BackupFailureKind.storage);
      return false;
    }
  }

  Future<void> _releaseHeldWrites() async {
    final release = _heldWriteLease;
    if (release == null) {
      return;
    }
    try {
      await release.release();
      _heldWriteLease = null;
      _resumeFailed = false;
      _pendingResume = null;
    } catch (_) {
      // A committed restore must never resume stale writers as a fallback.
      throw const BackupFailure(BackupFailureKind.storage);
    }
  }

  /// Retries the idempotent shell resume callback after a release failure.
  Future<bool> retryResume() async {
    if (_restoreCommitted) {
      return false;
    }
    final retry = _pendingResume;
    if (!_resumeFailed ||
        retry == null ||
        !_enter(BackupPhase.restoring, allowCleanupRecovery: true)) {
      return false;
    }
    try {
      await retry();
      _heldWriteLease = null;
      _pendingResume = null;
      _resumeFailed = false;
      _failure = null;
      return true;
    } catch (_) {
      _failure = const BackupFailure(BackupFailureKind.storage);
      return false;
    } finally {
      _leave();
    }
  }

  Future<void> _resumeAfterRestore(BackupWriteLease? release) async {
    if (release != null) {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await release.release();
          _heldWriteLease = null;
          _pendingResume = null;
          _resumeFailed = false;
          return;
        } catch (_) {
          // Retry an idempotent release before using the shell fallback.
        }
      }
    }
    // The fallback also covers a _quiesce callback that throws after pausing
    // some producers but before it can return its lease.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _onResume();
        _heldWriteLease = null;
        _pendingResume = null;
        _resumeFailed = false;
        return;
      } catch (_) {
        // Keep the callback available for an explicit UI retry.
      }
    }
    _resumeFailed = true;
    _pendingResume = _onResume;
    _failure = const BackupFailure(BackupFailureKind.storage);
  }

  bool _enter(
    BackupPhase phase, {
    bool allowCommittedRecovery = false,
    bool allowCleanupRecovery = false,
    bool allowRollbackRecovery = false,
  }) {
    if ((_restoreCommitted && !allowCommittedRecovery) ||
        (rollbackPending && !allowRollbackRecovery)) {
      return false;
    }
    if (_disposed ||
        _busy ||
        (_exportCleanupPending && !allowCleanupRecovery) ||
        (_resumeFailed && phase != BackupPhase.restoring)) {
      _failure = const BackupFailure(BackupFailureKind.busy);
      _notify();
      return false;
    }
    _busy = true;
    _failure = null;
    _phase = phase;
    _notify();
    return true;
  }

  void _leave() {
    _busy = false;
    _phase = BackupPhase.idle;
    if (_disposed && _discardAfterOperation) {
      _discardAfterOperation = false;
      _discardRepositoryPreviewSafely();
    }
    _notify();
  }

  void _discardRepositoryPreviewSafely() {
    try {
      _repository.discardPreview();
    } catch (_) {
      // Disposal cleanup must not mask a completed restore or leave the VM busy.
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static BackupFailure _mapFailure(Object error) => error is BackupFailure
      ? error
      : const BackupFailure(BackupFailureKind.storage);

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    if (_busy) {
      // A restore may still be validating, publishing, or rolling back. Do not
      // let disposal remove its staged files before the transaction settles.
      _discardAfterOperation = true;
    } else {
      _discardRepositoryPreviewSafely();
    }
    // 关闭页面不释放恢复租约：外壳必须先完成回滚，或重建已提交的数据。
    super.dispose();
  }
}
