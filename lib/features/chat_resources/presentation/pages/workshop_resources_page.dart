// 组装共享资源工坊列表，提供新建、编辑、确认删除、文件导入，以及预设的全局默认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../widgets/preset_labels.dart';
import '../widgets/resource_editor.dart';
import '../widgets/resource_form.dart';
import '../widgets/resource_workshop_controller.dart';
import '../widgets/worldbook_labels.dart';
import 'preset_editor_page.dart';
import 'worldbook_editor_page.dart';

class WorkshopResourcesPage extends StatefulWidget {
  const WorkshopResourcesPage({
    super.key,
    required this.kind,
    required this.repository,
    this.onImport,
  });
  final ResourceKind kind;
  final ResourceCatalogRepository repository;

  /// Lets the user choose a file to become a resource of [kind]; null where
  /// that kind has no files to import. Null result: nothing was chosen;
  /// [ResourceImportException]: the file cannot become one.
  final Future<CatalogResource?> Function()? onImport;
  @override
  State<WorkshopResourcesPage> createState() => _WorkshopResourcesPageState();
}

class _WorkshopResourcesPageState extends State<WorkshopResourcesPage> {
  late ResourceWorkshopController _controller;
  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _controller = ResourceWorkshopController(widget.repository);
    _controller.load();
  }

  @override
  void didUpdateWidget(WorkshopResourcesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _controller.dispose();
      _attach();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _edit([CatalogResource? resource]) async {
    final controller = _controller;
    final kind = widget.kind;
    Future<String?> save(CatalogResource value) async {
      final success = await controller.save(value, create: resource == null);
      return success
          ? null
          : resourceCatalogIssueMessage(
              controller.failure ?? ResourceCatalogIssue.save,
            );
    }

    // Presets and worldbooks are long lists and get a page; the rest fit a
    // dialog.
    final Widget? page = switch (kind) {
      ResourceKind.preset => PresetEditorPage(
        preset: resource as Preset?,
        onSave: save,
      ),
      ResourceKind.worldbook => WorldbookEditorPage(
        worldbook: resource as Worldbook?,
        onSave: save,
      ),
      ResourceKind.regex || ResourceKind.quickPhrase => null,
    };
    if (page != null) {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => page));
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          ResourceEditor(kind: kind, resource: resource, onSave: save),
    );
  }

  Future<void> _import() async {
    final controller = _controller;
    final kind = widget.kind;
    final CatalogResource? resource;
    try {
      resource = await widget.onImport!();
    } on ResourceImportException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(resourceImportIssueMessage(kind, error.issue))),
      );
      return;
    }
    if (resource == null ||
        resource.kind != kind ||
        !mounted ||
        !identical(controller, _controller)) {
      return;
    }
    await controller.save(resource, create: true);
  }

  Future<void> _delete(CatalogResource resource) async {
    final controller = _controller;
    if (!await confirmDelete(
      context,
      resource.name,
      message: '会话中的引用将失效，重新创建同名资源不会恢复引用。',
    )) {
      return;
    }
    if (mounted && identical(controller, _controller)) {
      await controller.delete(resource);
    }
  }

  String _summary(
    CatalogResource resource,
    ResourceCatalogSnapshot catalog,
  ) => switch (resource) {
    Preset() =>
      '${catalog.defaultPresetId == resource.id ? '全局默认 · ' : ''}${presetSummary(resource)}',
    Worldbook() => worldbookSummary(resource),
    RegexRule() =>
      '顺序 ${resource.order}，${resource.enabled ? '启用' : '停用'}\n${resource.pattern}',
    QuickPhrase() => '${resource.actionName}\n${resource.text}',
  };

  Future<void> _action(CatalogResource resource, String action) async {
    switch (action) {
      case 'edit':
        await _edit(resource);
      case 'delete':
        await _delete(resource);
      case 'default':
        await _controller.setDefaultPreset(resource.id);
      case 'clearDefault':
        await _controller.setDefaultPreset(null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final catalog = _controller.catalog;
      final usable =
          catalog != null && !_controller.busy && _controller.failure == null;
      final values = catalog == null
          ? <CatalogResource>[]
          : List<CatalogResource>.of(catalog.resources(widget.kind));
      if (widget.kind == ResourceKind.regex) {
        final original = {
          for (var index = 0; index < values.length; index++)
            values[index].id: index,
        };
        values.sort((a, b) {
          final order = (a as RegexRule).order.compareTo(
            (b as RegexRule).order,
          );
          return order == 0
              ? original[a.id]!.compareTo(original[b.id]!)
              : order;
        });
      }
      final canAdd =
          usable && values.length < ResourceCatalogLimits.resourcesPerKind;
      final canImport = widget.onImport != null;
      final importLabel = '导入${resourceKindTitle(widget.kind)}文件';
      return NyxPageScaffold(
        title: resourceKindTitle(widget.kind),
        actions: [
          if (canImport)
            IconButton(
              tooltip: importLabel,
              onPressed: canAdd ? _import : null,
              icon: const Icon(Icons.file_download_outlined),
            ),
          TextButton.icon(
            onPressed: canAdd ? () => _edit() : null,
            icon: const Icon(Icons.add),
            label: const Text('新建'),
          ),
        ],
        body: Column(
          children: [
            if (_controller.failure case final issue?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        resourceCatalogIssueMessage(issue),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _controller.busy ? null : _controller.load,
                        child: const Text('重新读取'),
                      ),
                    ),
                  ],
                ),
              ),
            if (catalog == null && _controller.busy)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (catalog == null)
              const Spacer()
            else if (values.isEmpty)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '还没有${resourceKindTitle(widget.kind)}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: canAdd ? () => _edit() : null,
                          icon: const Icon(Icons.add),
                          label: const Text('新建'),
                        ),
                        if (canImport) ...[
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: canAdd ? _import : null,
                            child: Text(importLabel),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
                  itemCount: values.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 12, endIndent: 12),
                  itemBuilder: (context, index) {
                    final resource = values[index];
                    return ListTile(
                      title: Text(
                        resource.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _summary(resource, catalog),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: usable ? () => _edit(resource) : null,
                      trailing: PopupMenuButton<String>(
                        enabled: usable,
                        tooltip: '${resource.name}操作',
                        onSelected: (value) => _action(resource, value),
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'edit', child: Text('编辑')),
                          if (resource is Preset)
                            PopupMenuItem(
                              value: catalog.defaultPresetId == resource.id
                                  ? 'clearDefault'
                                  : 'default',
                              child: Text(
                                catalog.defaultPresetId == resource.id
                                    ? '取消全局默认'
                                    : '设为全局默认',
                              ),
                            ),
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('删除'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            if (values.length >= ResourceCatalogLimits.resourcesPerKind)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Text('已达 32 项上限，可编辑或删除现有资源。'),
              ),
          ],
        ),
      );
    },
  );
}
