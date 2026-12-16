// 读取恢复诊断快照，并在有异常时经备份 ViewModel 的现有恢复入口重试，完成后重新读取。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/restore_diagnosis.dart';
import 'backup_view_model.dart';

final class RestoreDiagnosisViewModel extends ChangeNotifier {
  RestoreDiagnosisViewModel({required this._backup}) {
    _backup.addListener(_onBackupChanged);
  }

  final BackupViewModel _backup;
  RestoreDiagnosis? _diagnosis;
  bool _loading = true;
  bool _loadFailed = false;
  bool _retryFailed = false;
  int _revision = 0;
  bool _disposed = false;

  RestoreDiagnosis? get diagnosis => _diagnosis;
  bool get loading => _loading;
  bool get loadFailed => _loadFailed;
  bool get retryFailed => _retryFailed;
  bool get retrying => _backup.busy && _backup.phase == BackupPhase.restoring;

  /// 本次会话内恢复失败、尚未重试成功，磁盘记录之外也算异常。
  bool get sessionRecoveryPending =>
      _backup.rollbackPending || _backup.rebuildFailed || _backup.resumeFailed;

  bool get hasIssue => sessionRecoveryPending || (_diagnosis?.hasIssue ?? false);

  bool get canRetry =>
      hasIssue &&
      !_backup.busy &&
      (_backup.rollbackPending ? _backup.canRetryRecovery : true);

  void _onBackupChanged() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    final source = _backup.restoreDiagnostics;
    final revision = ++_revision;
    _loading = true;
    _loadFailed = false;
    _notify();
    if (source == null) {
      _diagnosis = const RestoreDiagnosis();
      _loading = false;
      _notify();
      return;
    }
    try {
      final next = await source.diagnoseRestore();
      if (_disposed || revision != _revision) return;
      _diagnosis = next;
    } catch (_) {
      if (_disposed || revision != _revision) return;
      _loadFailed = true;
    }
    _loading = false;
    _notify();
  }

  Future<void> retry() async {
    if (!canRetry) return;
    _retryFailed = false;
    _notify();
    final bool ok;
    if (_backup.rebuildFailed) {
      ok = await _backup.retryRebuild();
    } else if (_backup.resumeFailed) {
      ok = await _backup.retryResume();
    } else {
      ok = await _backup.retryInterruptedRestore();
    }
    if (_disposed) return;
    _retryFailed = !ok;
    await load();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _backup.removeListener(_onBackupChanged);
    super.dispose();
  }
}
