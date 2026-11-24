// 保存工坊目录状态并协调加载和编辑，页面不直接接触文件或存储实现。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';

String resourceCatalogIssueMessage(ResourceCatalogIssue issue) =>
    switch (issue) {
      ResourceCatalogIssue.load => '无法读取资源目录，请重试。',
      ResourceCatalogIssue.save => '无法写入资源，草稿已保留。',
      ResourceCatalogIssue.corrupt => '资源目录损坏，原文件未改动。',
      ResourceCatalogIssue.unsupported => '资源目录版本不受支持，原文件未改动。',
      ResourceCatalogIssue.invalid => '资源内容不符合要求。',
      ResourceCatalogIssue.tooLarge => '资源数量或内容超出限制。',
      ResourceCatalogIssue.conflict => '资源已变更，请保留草稿并重新打开。',
    };

final class ResourceWorkshopController extends ChangeNotifier {
  ResourceWorkshopController(this.repository);
  final ResourceCatalogRepository repository;
  ResourceCatalogSnapshot? catalog;
  ResourceCatalogIssue? failure;
  bool busy = false;
  bool _disposed = false;

  Future<bool> load() => _perform(repository.load);
  Future<bool> save(CatalogResource value, {required bool create}) => _perform(
    () => create ? repository.create(value) : repository.update(value),
  );
  Future<bool> delete(CatalogResource value) =>
      _perform(() => repository.delete(value));
  Future<bool> setDefaultPreset(String? id) {
    final current = catalog;
    if (current == null) return Future.value(false);
    return _perform(
      () => repository.setDefaultPreset(id, expectedRevision: current.revision),
    );
  }

  Future<bool> _perform(
    Future<ResourceCatalogSnapshot> Function() operation,
  ) async {
    if (busy || _disposed) return false;
    busy = true;
    failure = null;
    notifyListeners();
    try {
      final value = await operation();
      if (!_disposed) catalog = value;
      return true;
    } on ResourceCatalogException catch (error) {
      if (!_disposed) failure = error.issue;
      return false;
    } catch (_) {
      if (!_disposed) failure = ResourceCatalogIssue.save;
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
