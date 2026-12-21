// 管理备份与恢复预览状态，确认后原子追加，普通失败保留预览，冲突后重新选择。
import 'package:flutter/foundation.dart';
import 'package:nyx/core/platform/local_document_port.dart';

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
    try {
      await service.append(value);
    } catch (failure) {
      if (!_disposed &&
          ((failure is ResourceCatalogException &&
                  failure.issue == ResourceCatalogIssue.conflict) ||
              (failure is ResourceBackupException &&
                  failure.issue == ResourceBackupIssue.conflict))) {
        preview = null;
      }
      rethrow;
    }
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
      if (_disposed) return;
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
    } on LocalDocumentSaveException catch (failure) {
      if (!_disposed) {
        error = failure.recovery == LocalDocumentRecovery.reviewDestination
            ? '请核对刚才选择的导出文件，仅删除已确认不完整的副本，再换新文件名重试。'
            : switch (failure.issue) {
                LocalDocumentSaveIssue.busy => '文档选择器正忙，请稍后重试。',
                LocalDocumentSaveIssue.unavailable => '文档导出暂不可用，请重试。',
                LocalDocumentSaveIssue.failed => '无法导出资源包，请重试。',
              };
      }
    } on BackupDocumentException catch (failure) {
      if (!_disposed) {
        error = failure.recovery == LocalDocumentRecovery.reviewDestination
            ? '请核对刚才选择的导出文件，仅删除已确认不完整的副本，再换新文件名重试。'
            : switch (failure.issue) {
                BackupDocumentIssue.tooLarge => '资源包内容超出导出大小限制。',
                BackupDocumentIssue.busy => '文档选择器正忙，请稍后重试。',
                BackupDocumentIssue.unavailable => '文档导出暂不可用，请重试。',
                BackupDocumentIssue.failed => '无法导出资源包，请重试。',
              };
      }
    } on ResourceBackupException catch (failure) {
      if (!_disposed) {
        error = switch (failure.issue) {
          ResourceBackupIssue.empty => '没有可备份或恢复的资源。',
          ResourceBackupIssue.conflict => '目录已变化，请重新选择备份文件。',
          ResourceBackupIssue.cleanup => failure.exportSaved
              ? '资源包已导出，但应用缓存中的临时副本未能清理。无需重复导出，请在系统应用设置中清理缓存。'
              : '导出已取消，但应用缓存中的临时副本未能清理。请在系统应用设置中清理缓存。',
          _ => '无法处理资源包，请重试。',
        };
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
