// 组装供应商编辑页面，独立草稿与显式目录选择只在保存后返回配置列表。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../view_models/model_provider_view_model.dart';
import '../widgets/model_catalog_dialog.dart';
import '../widgets/model_connection_failure_notice.dart';
import '../widgets/model_connection_form.dart';
import '../widgets/model_delete_dialog.dart';
import '../widgets/model_editor_scaffold.dart';

class ModelProviderPage extends StatefulWidget {
  const ModelProviderPage({
    super.key,
    required this.repository,
    required this.configuration,
    this.provider,
    this.duplicate = false,
  }) : assert(!duplicate || provider != null);
  final ModelConnectionRepository repository;
  final ModelConfiguration configuration;
  final ModelProvider? provider;
  final bool duplicate;
  @override
  State<ModelProviderPage> createState() => _ModelProviderPageState();
}

class _ModelProviderPageState extends State<ModelProviderPage> {
  late final _model = ModelProviderViewModel(
    repository: widget.repository,
    configuration: widget.configuration,
    provider: widget.provider,
    duplicate: widget.duplicate,
  );
  final _editor = GlobalKey<ModelEditorScaffoldState>();
  final _nameFocus = FocusNode(),
      _addressFocus = FocusNode(),
      _keyFocus = FocusNode();
  bool _pickerOpen = false;

  Future<void> _add() async {
    if (_pickerOpen || _model.saving) return;
    _pickerOpen = true;
    final revision = _model.endpointRevision;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final ids = await showModelCatalog(
        context,
        viewModel: _model,
        endpointRevision: revision,
      );
      if (mounted && ids != null) {
        _model.addModels(ids, expectedRevision: revision);
      }
    } finally {
      _pickerOpen = false;
    }
  }

  Future<ModelConfiguration?> _save() async {
    final saved = await _model.save();
    if (mounted && saved == null) {
      if (_model.nameError != null) {
        _nameFocus.requestFocus();
      } else if (_model.addressError != null) {
        _addressFocus.requestFocus();
      } else if (_model.keyError != null) {
        _keyFocus.requestFocus();
      }
    }
    return saved;
  }

  Future<void> _remove(String id) async {
    final groups = _model.references(id);
    if (groups.isNotEmpty) {
      final groupId = await showModelReferences(context, groups);
      if (mounted && groupId != null) {
        await _editor.currentState?.openReferencedGroup(groupId);
      }
      return;
    }
    final provider = ModelProvider(
      id: _model.id,
      name: _model.name.text,
      baseUrl: _model.baseUrl.text,
      apiKey: _model.apiKey.text,
      modelIds: _model.modelIds.where((item) => item != id).toList(),
    );
    final deletion = await confirmModelDeletion(
      context,
      title: '删除模型？',
      affectsCurrent: _model.isCurrent(id),
      remaining: _model.configuration.putProvider(provider),
      message: '将移除模型「$id」，此操作无法撤销。',
    );
    if (mounted && deletion != null) {
      _model.removeModel(
        id,
        clearCurrent: true,
        replacement: deletion.replacement,
      );
    }
  }

  Future<void> _reload() async {
    if (!_model.dirty || await confirmModelDiscard(context)) {
      await _model.reload();
    }
  }

  @override
  void dispose() {
    _model.dispose();
    _nameFocus.dispose();
    _addressFocus.dispose();
    _keyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => ModelEditorScaffold(
      key: _editor,
      title: widget.duplicate
          ? '复制为新供应商'
          : widget.provider == null
          ? '添加供应商'
          : '编辑供应商',
      dirty: _model.dirty,
      saving: _model.saving,
      onSave: _save,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          ModelConnectionFailureNotice(message: _model.saveError),
          if (_model.conflict)
            TextButton(
              onPressed: _model.saving ? null : _reload,
              child: const Text('重新读取'),
            ),
          ModelConnectionForm(
            viewModel: _model,
            nameFocus: _nameFocus,
            addressFocus: _addressFocus,
            keyFocus: _keyFocus,
          ),
          const SizedBox(height: 24),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('已添加模型', style: Theme.of(context).textTheme.titleMedium),
              TextButton(
                key: const Key('provider-add-models'),
                onPressed: _model.saving ? null : _add,
                child: const Text('添加模型'),
              ),
            ],
          ),
          ModelConnectionFailureNotice(message: _model.modelsError),
          for (final id in _model.modelIds)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(id),
              trailing: IconButton(
                tooltip: '删除模型',
                onPressed: _model.saving ? null : () => _remove(id),
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ),
        ],
      ),
    ),
  );
}
