// 管理导入预览的稳定身份选择，确认后按预览修订原子追加，失败保留草稿。
import 'package:flutter/foundation.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../data/services/preset_companion_adopter.dart';
import '../../domain/repositories/resource_catalog_repository.dart';

final class ResourceImportViewModel extends ChangeNotifier {
  ResourceImportViewModel({
    required this.repository,
    required this.kind,
    required this.expectedRevision,
    required List<CatalogResource> drafts,
    required this.existingCount,
  }) : drafts = List.unmodifiable(drafts),
       _selected = {for (final resource in drafts) resource.id};
  final ResourceCatalogRepository repository;
  final ResourceKind kind;
  final int expectedRevision;
  final int existingCount;
  final List<CatalogResource> drafts;
  final Set<String> _selected;
  bool busy = false;
  bool _disposed = false;
  String? error;
  bool selected(CatalogResource value) => _selected.contains(value.id);
  int get selectedCount => _selected.length;
  int get room => ResourceCatalogLimits.resourcesPerKind - existingCount;
  void select(CatalogResource value, bool selected) {
    if (busy || _disposed) return;
    if (selected) {
      _selected.add(value.id);
    } else {
      _selected.remove(value.id);
    }
    notifyListeners();
  }

  Future<bool> confirm() async {
    if (busy || _disposed || _selected.isEmpty) return false;
    if (_selected.length > room) {
      error = '所选资源超过剩余容量，请减少选择。';
      notifyListeners();
      return false;
    }
    busy = true;
    error = null;
    notifyListeners();
    try {
      final selectedDrafts = [
        for (final value in drafts)
          if (selected(value)) value,
      ];
      await repository.append(selectedDrafts, expectedRevision: expectedRevision);
      await adoptPresetCompanionRegexScripts(
        repository,
        selectedDrafts.whereType<Preset>(),
      );
      return !_disposed;
    } on ResourceCatalogException catch (failure) {
      if (!_disposed) {
        error = switch (failure.issue) {
          ResourceCatalogIssue.conflict => '目录已变化，请取消并重新导入。',
          ResourceCatalogIssue.tooLarge => '资源数量或内容超出限制，请减少选择。',
          _ => '无法导入，预览已保留，请重试。',
        };
      }
      return false;
    } catch (_) {
      if (!_disposed) error = '无法导入，预览已保留，请重试。';
      return false;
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
