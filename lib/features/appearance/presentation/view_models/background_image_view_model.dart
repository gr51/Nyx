// 管理工坊背景默认值的加载、原子保存和有界图像复用。
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../domain/models/background_image.dart';
import '../../domain/repositories/background_image_repository.dart';

final class BackgroundImageViewModel extends ChangeNotifier {
  BackgroundImageViewModel(this.repository) {
    ready = reload();
  }
  final BackgroundImageRepository repository;
  late final Future<void> ready;
  BackgroundImageSelection selection = const BackgroundImageSelection.none();
  bool loading = false;
  bool loadFailed = false;
  bool saving = false;
  int assetRevision = 0;
  bool _disposed = false;
  BackgroundImageRef? _resolvedAsset;
  Future<Uint8List>? _resolvedBytes;

  Future<void> reload() async {
    if (loading || saving || _disposed) return;
    loading = true;
    _notify();
    try {
      final next = await repository.loadDefault();
      if (_disposed) return;
      selection = next;
      loadFailed = false;
      refreshAssets();
    } catch (_) {
      if (!_disposed) loadFailed = true;
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<bool> select(BackgroundImageSelection next) async {
    if (_disposed || loading || loadFailed || saving) return false;
    saving = true;
    _notify();
    try {
      await repository.saveDefault(next);
      if (_disposed) return false;
      selection = next;
      return true;
    } finally {
      saving = false;
      _notify();
    }
  }

  void refreshAssets() {
    if (_disposed) return;
    _resolvedAsset = null;
    _resolvedBytes = null;
    assetRevision++;
    _notify();
  }

  Future<Uint8List> resolve(BackgroundImageRef asset) {
    if (_resolvedAsset != asset || _resolvedBytes == null) {
      _resolvedAsset = asset;
      _resolvedBytes = repository.loadImage(asset);
    }
    return _resolvedBytes!;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
