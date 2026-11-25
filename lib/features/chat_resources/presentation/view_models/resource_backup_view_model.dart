// 管理备份与恢复预览状态，确认后才调用一次原子追加，失败保留预览。
import 'package:flutter/foundation.dart';

import '../../domain/repositories/resource_backup_service.dart';
import '../../domain/repositories/resource_catalog_repository.dart';

final class ResourceBackupViewModel extends ChangeNotifier {
  ResourceBackupViewModel(this.service);
  final ResourceBackupService service;
  ResourceBackupPreview? preview;
  bool busy = false;
  bool _disposed = false;
  String? error;
  Future<void> export() => _run(service.exportBackup);
  Future<void> pick() => _run(() async {
    final value = await service.pickRestore();
    if (!_disposed && value != null) preview = value;
  });
  Future<void> confirm() => _run(() async {
    final value = preview;
    if (value == null) return;
    await service.append(value);
    if (!_disposed) preview = null;
  });
  void discard() {
    if (busy || _disposed) return;
    preview = null;
    error = null;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on ResourceCatalogException catch (failure) {
      if (!_disposed) {
        error = switch (failure.issue) {
          ResourceCatalogIssue.conflict => '目录已变化，请重新选择备份文件。',
          ResourceCatalogIssue.tooLarge => '资源数量或内容超出限制。',
          ResourceCatalogIssue.corrupt ||
          ResourceCatalogIssue.unsupported ||
          ResourceCatalogIssue.invalid => '资源包无效或版本不受支持。',
          _ => '无法读写资源，请重试。',
        };
      }
    } on ResourceBackupException catch (failure) {
      if (!_disposed) {
        error = failure.issue == ResourceBackupIssue.empty
            ? '没有可备份或恢复的资源。'
            : '无法处理资源包，请重试。';
      }
    } catch (_) {
      if (!_disposed) error = '无法处理资源包，请重试。';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
