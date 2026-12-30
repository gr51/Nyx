// 管理共享资源工坊的目录、搜索与写入状态，过滤不改变目录内容或会话引用。
import 'package:flutter/widgets.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/repositories/resource_export_repository.dart';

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

final class WorkshopResourcesViewModel extends ChangeNotifier {
  WorkshopResourcesViewModel({required this.repository, required this.kind}) {
    search.addListener(notifyListeners);
  }

  final ResourceCatalogRepository repository;
  final ResourceKind kind;
  final search = TextEditingController();
  ResourceCatalogSnapshot? catalog;
  ResourceCatalogIssue? failure;
  bool busy = false;
  bool _disposed = false;

  List<CatalogResource> get resources => catalog?.resources(kind) ?? const [];
  bool get usable => catalog != null && !busy && failure == null;
  bool get canAdd =>
      usable && resources.length < ResourceCatalogLimits.resourcesPerKind;

  List<CatalogResource> get visibleResources {
    final query = search.text.trim().toLowerCase();
    if (query.isEmpty) return resources;
    return [
      for (final resource in resources)
        if (_mentions(resource, query)) resource,
    ];
  }

  Future<String?> export(
    CatalogResource resource,
    ResourceExportRepository exporter,
  ) async {
    if (busy || _disposed) return null;
    busy = true;
    notifyListeners();
    try {
      await exporter.export(resource);
      return null;
    } on ResourceExportException catch (error) {
      return switch (error.issue) {
        ResourceExportIssue.tooLarge => '资源过大，无法导出。',
        ResourceExportIssue.unsupported => '此资源含目标格式无法保留的设置，请改用原生备份。',
        ResourceExportIssue.save => '无法导出文件，请重试。',
      };
    } catch (_) {
      return '无法导出文件，请重试。';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> load() =>
      _perform(repository.load, fallback: ResourceCatalogIssue.load);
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
    Future<ResourceCatalogSnapshot> Function() operation, {
    ResourceCatalogIssue fallback = ResourceCatalogIssue.save,
  }) async {
    if (busy || _disposed) return false;
    busy = true;
    failure = null;
    notifyListeners();
    try {
      final value = await operation();
      if (_disposed) return false;
      catalog = value;
      return true;
    } on ResourceCatalogException catch (error) {
      if (!_disposed) failure = error.issue;
      return false;
    } catch (_) {
      if (!_disposed) failure = fallback;
      return false;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    search.removeListener(notifyListeners);
    search.dispose();
    super.dispose();
  }
}

bool _mentions(CatalogResource resource, String query) {
  bool contains(String text) => text.toLowerCase().contains(query);
  if (contains(resource.name)) return true;
  return switch (resource) {
    Preset() =>
      contains(resource.newChatPrompt) ||
          contains(resource.newExampleChatPrompt) ||
          resource.prompts.any(
            (prompt) => contains(prompt.name) || contains(prompt.content),
          ),
    Worldbook() => resource.entries.any(
      (entry) => [
        entry.name,
        entry.content,
        entry.group,
        ...entry.keys,
        ...entry.secondaryKeys,
      ].any(contains),
    ),
    RegexRule() =>
      contains(resource.pattern) ||
          contains(resource.replacement) ||
          resource.trimStrings.any(contains),
    QuickPhrase() => contains(resource.actionName) || contains(resource.text),
  };
}
