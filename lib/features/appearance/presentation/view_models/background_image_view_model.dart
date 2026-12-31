// 管理背景图默认值与导入，并为备份同步冻结选择、排空读写及退役旧缓存。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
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
  int _storageGeneration = 0;
  bool _disposed = false;
  bool _pausedForBackup = false;
  bool _retiredAfterRestore = false;
  bool _operationFailed = false;
  bool _needsReload = false;
  final Set<Future<void>> _operations = {};
  BackgroundImageRef? _resolvedAsset;
  Future<Uint8List>? _resolvedBytes;

  bool get _inactive => _disposed || _pausedForBackup || _retiredAfterRestore;
  bool get storageAvailable => !_inactive;

  /// 冻结、退役或销毁后，旧导入结果不再拥有发布权。
  int get storageGeneration => _storageGeneration;

  bool get supportsCatalog => repository is BackgroundImageCatalog;
  bool get canPickImage => storageAvailable && !picking && !loading && !saving;
  bool get canSelectDefault => canPickImage && !loadFailed;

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
    if (!canSelectDefault) {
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

  /// 目录读取也须排空，避免恢复替换目录后发布旧快照。
  Future<BackgroundImageCatalogSnapshot?> listImages() async {
    final catalog = repository;
    if (_inactive || catalog is! BackgroundImageCatalog) return null;

    final operation = _beginOperation();
    try {
      final snapshot = await catalog.listImages();
      return _inactive ? null : snapshot;
    } catch (_) {
      if (_inactive) return null;
      throw const BackgroundImageException(BackgroundImageIssue.storage);
    } finally {
      _finishOperation(operation);
    }
  }

  /// UI must call this tracked import instead of repository.pickImage().
  /// A frozen/retired owner or a late result returns null; no selection is saved.
  Future<BackgroundImageRef?> pickImage() async {
    if (!canPickImage) {
      return null;
    }
    final generation = _storageGeneration;
    bool isCurrent() => !_inactive && generation == _storageGeneration;
    final operation = _beginOperation();
    picking = true;
    _notify();
    BackgroundImageRef? asset;
    try {
      if (!isCurrent()) {
        return null;
      }
      final source = repository;
      asset = source is BackgroundImageGuardedImport
          ? await source.pickImageGuarded(isCurrent: isCurrent)
          : await source.pickImage();
      if (!isCurrent()) {
        _needsReload = true;
        return null;
      }
      _operationFailed = false;
      if (asset != null) _invalidateAssets();
    } catch (error) {
      if (!isCurrent()) {
        _needsReload = true;
        return null;
      }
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
    // 结束通知也可能同步冻结或退役；返回引用前再次核对发布租约。
    if (!isCurrent()) {
      _needsReload = true;
      return null;
    }
    return asset;
  }

  void refreshAssets() {
    if (_inactive) return;
    _invalidateAssets();
    _notify();
  }

  void _invalidateAssets() {
    _resolvedAsset = null;
    _resolvedBytes = null;
    assetRevision++;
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
      }, onError: (Object _, StackTrace _) {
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
    if (_retiredAfterRestore || _pausedForBackup) return;
    _storageGeneration++;
    _pausedForBackup = true;
    _notifyOutsideBuild();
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
    if (_retiredAfterRestore) return;
    _storageGeneration++;
    _pausedForBackup = true;
    _retiredAfterRestore = true;
    _resolvedAsset = null;
    _resolvedBytes = null;
    _notifyOutsideBuild();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _notifyOutsideBuild() {
    if (_disposed) return;
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (!_disposed) _notify();
        });
        return;
      }
    } on AssertionError {
      // 纯 Dart 环境未初始化 SchedulerBinding 时直接同步通知。
    }
    _notify();
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _storageGeneration++;
    _disposed = true;
    super.dispose();
  }
}
