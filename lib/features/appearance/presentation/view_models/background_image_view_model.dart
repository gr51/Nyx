// 管理背景图默认值与导入，并为备份同步冻结选择、排空读写及退役旧缓存。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../../domain/models/background_image.dart';
import '../../domain/repositories/background_image_repository.dart';

final class BackgroundImageViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
  BackgroundImageViewModel(this.repository) {
    ready = reload();
  }

  final BackgroundImageRepository repository;
  late final Future<void> ready;
  BackgroundImageSelection selection = const BackgroundImageSelection.none();
  bool loading = false;
  bool loadFailed = false;
  bool saving = false;
  bool picking = false;
  int assetRevision = 0;
  bool _disposed = false;
  bool _pausedForBackup = false;
  bool _retiredAfterRestore = false;
  bool _operationFailed = false;
  bool _needsReload = false;
  final Set<Future<void>> _operations = {};
  BackgroundImageRef? _resolvedAsset;
  Future<Uint8List>? _resolvedBytes;

  bool get _inactive => _disposed || _pausedForBackup || _retiredAfterRestore;

  Future<void> reload() async {
    if (loading || saving || picking || _inactive) {
      return;
    }
    await _reload();
  }

  Future<void> _reload() async {
    final operation = _beginOperation();
    loading = true;
    _notify();
    try {
      final next = await repository.loadDefault();
      if (_disposed || _retiredAfterRestore) {
        return;
      }
      if (_pausedForBackup) {
        _needsReload = true;
        return;
      }
      selection = next;
      loadFailed = false;
      _operationFailed = false;
      _needsReload = false;
      refreshAssets();
    } catch (_) {
      _operationFailed = true;
      _needsReload = true;
      if (!_disposed) {
        loadFailed = true;
      }
    } finally {
      loading = false;
      _finishOperation(operation);
      _notify();
    }
  }

  Future<bool> select(BackgroundImageSelection next) async {
    if (_inactive || loading || loadFailed || saving || picking) {
      return false;
    }
    final operation = _beginOperation();
    saving = true;
    _notify();
    try {
      // A listener can synchronously freeze this owner during notification.
      if (_inactive) {
        return false;
      }
      await repository.saveDefault(next);
      if (_inactive) {
        _needsReload = true;
        return false;
      }
      selection = next;
      _operationFailed = false;
      return true;
    } catch (error) {
      _operationFailed = true;
      _needsReload = true;
      throw BackgroundImageException(error is BackgroundImageException
          ? error.issue
          : BackgroundImageIssue.storage);
    } finally {
      saving = false;
      _finishOperation(operation);
      _notify();
    }
  }

  /// UI must call this tracked import instead of repository.pickImage().
  /// A frozen/retired owner or a late result returns null; no selection is saved.
  Future<BackgroundImageRef?> pickImage() async {
    if (_inactive || picking || loading || saving) {
      return null;
    }
    final operation = _beginOperation();
    picking = true;
    _notify();
    try {
      if (_inactive) {
        return null;
      }
      final asset = await repository.pickImage();
      if (_inactive) {
        _needsReload = true;
        return null;
      }
      _operationFailed = false;
      return asset;
    } catch (error) {
      _operationFailed = true;
      _needsReload = true;
      throw BackgroundImageException(error is BackgroundImageException
          ? error.issue
          : BackgroundImageIssue.storage);
    } finally {
      picking = false;
      _finishOperation(operation);
      _notify();
    }
  }

  void refreshAssets() {
    if (_inactive) {
      return;
    }
    _resolvedAsset = null;
    _resolvedBytes = null;
    assetRevision++;
    _notify();
  }

  Future<Uint8List> resolve(BackgroundImageRef asset) {
    if (_inactive) {
      return Future.error(StateError('Background image owner is paused'));
    }
    if (_resolvedAsset != asset || _resolvedBytes == null) {
      final operation = _beginOperation();
      _resolvedAsset = asset;
      final loaded = Future<Uint8List>.sync(() => repository.loadImage(asset));
      _resolvedBytes = loaded;
      unawaited(loaded.then<void>((_) {
        if (_inactive && identical(_resolvedBytes, loaded)) {
          _resolvedBytes = null;
          _resolvedAsset = null;
        }
        _finishOperation(operation);
      }, onError: (Object _, StackTrace __) {
        if (identical(_resolvedBytes, loaded)) {
          _resolvedBytes = null;
          _resolvedAsset = null;
        }
        _finishOperation(operation);
      }));
    }
    return _resolvedBytes!;
  }

  Completer<void> _beginOperation() {
    final operation = Completer<void>();
    _operations.add(operation.future);
    return operation;
  }

  void _finishOperation(Completer<void> operation) {
    _operations.remove(operation.future);
    operation.complete();
  }

  @override
  void pauseForBackup() {
    if (_retiredAfterRestore) {
      return;
    }
    _pausedForBackup = true;
  }

  @override
  Future<void> drainForBackup() async {
    if (!_pausedForBackup || _retiredAfterRestore) {
      return;
    }
    while (_operations.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_operations));
    }
    if (_operationFailed) {
      throw StateError('Background image operation did not drain cleanly');
    }
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_disposed || _retiredAfterRestore) {
      return;
    }
    // Reconcile accepted late saves while still frozen, before exposing edits.
    if (_needsReload) {
      try {
        final next = await repository.loadDefault();
        if (_disposed || _retiredAfterRestore) {
          return;
        }
        selection = next;
        loadFailed = false;
        _operationFailed = false;
        _needsReload = false;
      } catch (_) {
        throw StateError('Background image reload failed');
      }
    }
    _pausedForBackup = false;
    refreshAssets();
  }

  @override
  void retireAfterRestore() {
    _pausedForBackup = true;
    _retiredAfterRestore = true;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    super.dispose();
  }
}
