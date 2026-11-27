// 组装插件工坊的包管理、权限预览确认和版本卸载，仓库由应用装配注入。
import 'package:material_ui/material_ui.dart';

import '../../data/services/plugin_package_picker.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../view_models/plugins_view_model.dart';
import '../widgets/plugin_install_preview_dialog.dart';
import '../widgets/plugin_registry_list.dart';
import '../widgets/plugin_registry_scaffold.dart';
import '../widgets/plugins_search_field.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({
    super.key,
    required this.repository,
    this.picker,
    this.onDiagnoseExtension,
    this.onOpenCompatRuntime,
    this.onOpenMatrix,
  });
  final PluginPackageRepository repository;
  final PickPluginPackage? picker;
  final VoidCallback? onDiagnoseExtension;
  final VoidCallback? onOpenCompatRuntime;
  final VoidCallback? onOpenMatrix;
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

  Future<void> _import() async {
    await _viewModel.prepareImport();
    if (!mounted || _viewModel.preview == null) return;
    final preview = _viewModel.preview!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => PluginInstallPreviewDialog(preview: preview),
    );
    if (!mounted) return;
    if (confirmed == true) {
      await _viewModel.confirmImport(preview.manifest.capabilities);
    } else {
      _viewModel.cancelImport();
    }
  }

  Future<void> _remove(PluginInstallation installation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('卸载插件'),
        content: Text('卸载「${installation.manifest.name}」？安装新版本后，需要在会话中重新授权。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认卸载'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _viewModel.remove(installation);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _viewModel,
    builder: (context, _) => PluginRegistryScaffold(
      onImport: _import,
      onDiagnoseExtension: widget.onDiagnoseExtension,
      onOpenCompatRuntime: widget.onOpenCompatRuntime,
      onOpenMatrix: widget.onOpenMatrix,
      busy: _viewModel.busy,
      error: _viewModel.error,
      onDismissError: _viewModel.clearError,
      onRetry: () {
        if (_viewModel.retryImport) {
          _import();
        } else {
          _viewModel.reload();
        }
      },
      searchField: PluginsSearchField(
        controller: _searchController,
        focusNode: _searchFocus,
        onChanged: _viewModel.updateQuery,
        onClear: _clearSearch,
        onSubmit: _searchFocus.unfocus,
        hasQuery: _viewModel.hasQuery,
      ),
      body: PluginRegistryList(
        hasQuery: _viewModel.hasQuery,
        installations: _viewModel.installed,
        busy: _viewModel.busy,
        onRemove: _remove,
      ),
    ),
  );
}
