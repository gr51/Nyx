// 组装统一插件目录、随应用提供的原生插件预览、包管理与版本卸载。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../data/services/plugin_package_picker.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../view_models/plugins_view_model.dart';
import '../widgets/plugin_install_preview_dialog.dart';
import '../widgets/plugin_registry_list.dart';
import '../widgets/plugin_registry_scaffold.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key, required this.repository, this.picker});
  final PluginInstallationRepository repository;
  final PickPluginPackage? picker;
  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  late final PluginsViewModel _viewModel;
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _viewModel = PluginsViewModel(
      repository: widget.repository,
      picker: widget.picker ?? pickPluginPackage,
    );
    _viewModel.reload();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    _viewModel.clearQuery();
    _searchFocus.requestFocus();
  }

  void _clearFilters() {
    _searchController.clear();
    _viewModel.clearFilters();
    _searchFocus.requestFocus();
  }

  Future<void> _retry() async {
    await _viewModel.retry();
    await _confirmPreview();
  }

  Future<void> _confirmPreview() async {
    if (!mounted || _viewModel.preview == null) return;
    final preview = _viewModel.preview!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => PluginInstallPreviewDialog(
        preview: preview,
        previous: _viewModel.previous,
        supportsUpgrade: _viewModel.supportsUpgrade,
      ),
    );
    if (!mounted) return;
    if (confirmed == true) {
      await _viewModel.confirmImport();
    } else {
      _viewModel.cancelImport();
    }
  }

  Future<void> _import() async {
    await _viewModel.prepareImport();
    await _confirmPreview();
  }

  Future<void> _importFromUrl() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('从链接安装插件', 'Install Plugin from URL')),
          content: TextField(
            key: const Key('plugin-install-url-input'),
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'https://example.com/plugin.tpg',
              labelText: s.text('插件包链接 (.tpg)', 'Plugin Package URL (.tpg)'),
            ),
            onSubmitted: (value) => Navigator.pop(context, value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text(s.text('下载并预览', 'Download & Preview')),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (!mounted || url == null || url.isEmpty) return;
    await _viewModel.prepareImportFromUrl(url);
    await _confirmPreview();
  }

  Future<void> _remove(PluginRegistryEntry entry) async {
    final theme = Theme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(
            s.text('卸载「${entry.record.name}」？', 'Uninstall "${entry.record.name}"?'),
          ),
          content: Text(
            entry.isAppProvided
                ? s.text(
                    '卸载后插件不会参与新会话运行，随时可在此重新安装。',
                    'After uninstalling, this plugin will not run in new sessions. You can reinstall it here anytime.',
                  )
                : s.text(
                    '卸载后需要重新导入安装包，并在会话中重新启用。',
                    'After uninstalling, you will need to re-import the package and re-enable it in sessions.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
              ),
              child: Text(s.text('确认卸载', 'Uninstall')),
            ),
          ],
        );
      },
    );
    if (mounted && confirmed == true) await _viewModel.remove(entry);
  }

  void _openDetail(PluginRegistryEntry entry) {
    final id = entry.record.id;
    final entryBusy = _viewModel.busy || _viewModel.isEntryBusy(id);
    final failed = _viewModel.isEntryFailed(id);
    showPluginDetailSheet(
      context,
      entry: entry,
      busy: entryBusy,
      failed: failed,
      onToggle: entry.isAppProvided && entry.installed
          ? (enabled) => _viewModel.setBuiltinEnabled(id, enabled)
          : null,
      onInstall: entry.isAppProvided && !entry.installed
          ? () => _viewModel.setBuiltinInstalled(id, true)
          : null,
      onRemove: entry.installed ? () => _remove(entry) : null,
      onRetry: failed ? () => _viewModel.retryEntry(id) : null,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _viewModel,
    builder: (context, _) => PluginRegistryScaffold(
      onImport: _import,
      onImportFromUrl: _importFromUrl,
      busy: _viewModel.busy,
      error: _viewModel.error,
      onDismissError: _viewModel.clearError,
      onRetry: _retry,
      searchField: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('plugins-search-input'),
            controller: _searchController,
            focusNode: _searchFocus,
            textInputAction: TextInputAction.search,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: _viewModel.updateQuery,
            onSubmitted: (_) => _searchFocus.unfocus(),
            decoration: InputDecoration(
              hintText: NyxStrings.tr(context, '搜索插件', 'Search plugins'),
              prefixIcon: const ExcludeSemantics(
                child: Icon(Icons.search_rounded),
              ),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      tooltip: NyxStrings.tr(context, '清空搜索', 'Clear search'),
                      onPressed: _clearSearch,
                      icon: const Icon(Icons.close_rounded),
                    )
                  : null,
            ),
          ),
          if (_viewModel.totalCount > 0) ...[
            const SizedBox(height: 10),
            PluginRegistryFilters(
              filter: _viewModel.filter,
              hasFailures: _viewModel.hasBuiltinFailures,
              onChanged: _viewModel.updateFilter,
            ),
          ],
        ],
      ),
      body: PluginRegistryList(
        hasQuery: _viewModel.hasQuery,
        filter: _viewModel.filter,
        entries: _viewModel.entries,
        busy: _viewModel.busy,
        loading: _viewModel.loadingPackages,
        packageError: _viewModel.packageLoadError,
        onReload: _viewModel.reload,
        onClearFilters: _clearFilters,
        onImport: _import,
        onRemove: _remove,
        onToggle: (entry, enabled) =>
            _viewModel.setBuiltinEnabled(entry.record.id, enabled),
        onInstall: (entry) =>
            _viewModel.setBuiltinInstalled(entry.record.id, true),
        isEntryBusy: (entry) => _viewModel.isEntryBusy(entry.record.id),
        isEntryFailed: (entry) => _viewModel.isEntryFailed(entry.record.id),
        onRetryEntry: (entry) => _viewModel.retryEntry(entry.record.id),
        onOpenDetail: _openDetail,
      ),
    ),
  );
}
