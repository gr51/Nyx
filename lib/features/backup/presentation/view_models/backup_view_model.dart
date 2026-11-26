// 管理全量备份的阶段、占用、预览、失败分类及恢复前后的应用静默与重建。
import 'package:flutter/foundation.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_preview.dart';
import '../../domain/backup_repository.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';

enum BackupPhase {
  idle,
  measuring,
  exporting,
  picking,
  previewing,
  restoring,
}

/// Idempotently resumes write scheduling after a restore transaction ends.
typedef BackupWriteLease = Future<void> Function();

final class BackupViewModel extends ChangeNotifier {
  /// [quiesce] stops all writers and returns an idempotent release lease.
  /// [onResume] is an idempotent, shell-wide fallback safe after partial
  /// quiesce or repeated lease release failures.
  BackupViewModel({
    required BackupRepository repository,
    required Future<BackupWriteLease> Function() quiesce,
    required Future<void> Function() onResume,
    required void Function() onRestored,
  }) : _repository = repository,
       _quiesce = quiesce,
       _onResume = onResume,
       _onRestored = onRestored;

  final BackupRepository _repository;
  final Future<BackupWriteLease> Function() _quiesce;
  final Future<void> Function() _onResume;
  final void Function() _onRestored;
  List<BackupSectionUsage> _usage = const [];
  BackupPreview? _preview;
  BackupFailure? _failure;
  BackupPhase _phase = BackupPhase.idle;
  bool _busy = false;
  bool _disposed = false;
  bool _restoreCommitted = false;
  bool _rebuildFailed = false;
  bool _resumeFailed = false;
  bool _discardAfterOperation = false;
  Future<void> Function()? _pendingResume;

  List<BackupSectionUsage> get usage => _usage;
  BackupPreview? get preview => _preview;
  BackupFailure? get failure => _failure;
  BackupPhase get phase => _phase;
  bool get busy => _busy;
  bool get restoreCommitted => _restoreCommitted;
  bool get rebuildFailed => _rebuildFailed;
  bool get resumeFailed => _resumeFailed;
  bool get canClose => !_busy && !_rebuildFailed && !_resumeFailed;
  Map<BackupSection, int> get skippedEntries => _repository.skippedEntries;

  Future<void> loadUsage() async {
    if (!_enter(BackupPhase.measuring)) {
      return;
    }
    try {
      _usage = await _repository.measure();
    } catch (error) {
      _failure = _mapFailure(error);
    } finally {
      _leave();
    }
  }

  Future<BackupExportOutcome> export(Set<BackupSection> sections) async {
    if (!_enter(BackupPhase.exporting)) {
      return BackupExportOutcome.failed;
    }
    try {
      return await _repository.export(Set<BackupSection>.of(sections));
    } catch (error) {
      _failure = _mapFailure(error);
      return BackupExportOutcome.failed;
    } finally {
      _leave();
    }
  }

  Future<bool> pickRestore() async {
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
    if (_busy) {
      _failure = const BackupFailure(BackupFailureKind.busy);
      _notify();
      return;
    }
    _preview = null;
    _repository.discardPreview();
    _notify();
  }

  Future<bool> restore(Set<BackupSection> sections) async {
    if (_restoreCommitted || _resumeFailed) {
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
    BackupWriteLease? releaseWrites;
    var restored = false;
    try {
      // If quiesce fails, its implementation must undo any partial pause.
      // A returned lease is always released after publish or rollback ends.
      releaseWrites = await _quiesce();
      restored = await _repository.restore(Set<BackupSection>.of(sections));
      if (!restored) {
        _failure = const BackupFailure(BackupFailureKind.corrupted);
      } else {
        _restoreCommitted = true;
        _preview = null;
        _usage = const [];
        try {
          _onRestored();
        } catch (_) {
          // Data is committed. Keep the prompt visible and prevent a second
          // restore or closing until the shell resolves the stale state.
          _rebuildFailed = true;
          _failure = const BackupFailure(BackupFailureKind.storage);
        }
      }
    } catch (error) {
      _failure = _mapFailure(error);
    } finally {
      final release = releaseWrites;
      await _resumeAfterRestore(release);
      _leave();
      if (restored) {
        // The callback owns rebuilding, but an exported usage snapshot is stale.
        _usage = const [];
        _notify();
      }
    }
    return restored;
  }

  /// Retries the idempotent shell resume callback after a release failure.
  Future<bool> retryResume() async {
    final retry = _pendingResume;
    if (!_resumeFailed || retry == null || !_enter(BackupPhase.restoring)) {
      return false;
    }
    try {
      await retry();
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
          await release();
          return;
        } catch (_) {
          // Retry an idempotent release before using the shell fallback.
        }
      }
    }
    // The fallback also covers a quiesce callback that throws after pausing
    // some producers but before it can return its lease.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _onResume();
        return;
      } catch (_) {
        // Keep the callback available for an explicit UI retry.
      }
    }
    _resumeFailed = true;
    _pendingResume = _onResume;
    _failure = const BackupFailure(BackupFailureKind.storage);
  }

  bool _enter(BackupPhase phase) {
    if (_disposed || _busy || (_resumeFailed && phase != BackupPhase.restoring)) {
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
    super.dispose();
  }
}
