// 组装供应商编辑页面，独立草稿、显式目录选择与连接测试只在保存后返回配置列表。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/repositories/model_connection_tester.dart';
import '../../domain/services/model_configuration_validation.dart';
import '../view_models/model_provider_view_model.dart';
import '../widgets/model_catalog_dialog.dart';
import '../widgets/model_connection_failure_notice.dart';
import '../widgets/model_connection_form.dart';
import '../widgets/model_connection_test_panel.dart';
import '../widgets/model_delete_dialog.dart';
import '../widgets/model_editor_scaffold.dart';
import '../widgets/model_extra_body_field.dart';
import '../widgets/model_id_search_field.dart';
import '../widgets/model_override_sheet.dart';
import '../widgets/model_protocol_controls.dart';
import '../widgets/model_request_headers.dart';
import '../widgets/model_request_timeout_field.dart';

class ModelProviderPage extends StatefulWidget {
  const ModelProviderPage({
    super.key,
    required this.repository,
    required this.configuration,
    this.connectionTester,
    this.provider,
    this.duplicate = false,
  }) : assert(!duplicate || provider != null);
  final ModelConnectionRepository repository;
  final ModelConfiguration configuration;
  final ModelConnectionTester? connectionTester;
  final ModelProvider? provider;
  final bool duplicate;
  @override
  State<ModelProviderPage> createState() => _ModelProviderPageState();
}

class _ModelProviderPageState extends State<ModelProviderPage> {
  late final _model = ModelProviderViewModel(
    repository: widget.repository,
    configuration: widget.configuration,
    connectionTester: widget.connectionTester,
    provider: widget.provider,
    duplicate: widget.duplicate,
  );
  final _editor = GlobalKey<ModelEditorScaffoldState>();
  final _nameFocus = FocusNode(),
      _addressFocus = FocusNode(),
      _keyFocus = FocusNode(),
      _bodyFocus = FocusNode(),
      _timeoutFocus = FocusNode();
  bool _pickerOpen = false;
  // Most providers need neither, so the section opens only around content.
  late bool _advancedOpen =
      _model.headers.isNotEmpty ||
      _model.extraBody.text.isNotEmpty ||
      _model.requestTimeout.text.isNotEmpty ||
      _model.thinkingMode != ThinkingMode.auto ||
      _model.reasoningEffort != ReasoningEffort.auto ||
      _model.defaultUserAgent != DefaultUserAgent.browser;
  int _bodyRejections = 0;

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
      final body = _model.extraBodyError != null;
      final timeout = _model.timeoutError != null;
      if (timeout && !_advancedOpen) setState(() => _advancedOpen = true);
      if (body) {
        // The parameters may be folded away or still hiding their error.
        setState(() {
          _advancedOpen = true;
          _bodyRejections++;
        });
      }
      if (_model.nameError != null) {
        _nameFocus.requestFocus();
      } else if (_model.addressError != null) {
        _addressFocus.requestFocus();
      } else if (_model.keyError != null) {
        _keyFocus.requestFocus();
      } else if (timeout) {
        _timeoutFocus.requestFocus();
      } else if (body) {
        _bodyFocus.requestFocus();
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
      streaming: _model.streaming,
      modelStreaming: {
        for (final entry in _model.modelStreaming.entries)
          if (entry.key != id) entry.key: entry.value,
      },
      modelContextTokens: {
        for (final entry in _model.modelContextTokens.entries)
          if (entry.key != id) entry.key: entry.value,
      },
    );
    final deletion = await confirmModelDeletion(
      context,
      title: NyxStrings.tr(context, '删除模型？', 'Delete model?'),
      affectsCurrent: _model.isCurrent(id),
      remaining: _model.configuration.putProvider(provider),
      message: NyxStrings.tr(
        context,
        '将移除模型「$id」，此操作无法撤销。',
        'Will remove model "$id". This cannot be undone.',
      ),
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
    _bodyFocus.dispose();
    _timeoutFocus.dispose();
    super.dispose();
  }

  Future<void> _editModelOverrides(String id) async {
    if (_model.saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final draft = await showModelOverrideSheet(
      context,
      modelId: id,
      providerStreaming: _model.streaming,
      currentStreamingOverride: _model.hasModelStreamingOverride(id)
          ? _model.isModelStreaming(id)
          : null,
      currentContextTokens: _model.modelContextTokensFor(id),
      globalContextTokens: _model.configuration.contextTokens,
    );
    if (!mounted || draft == null) return;
    _model.setModelStreamingOverride(id, draft.streamingOverride);
    _model.setModelContextTokens(id, draft.contextTokens);
  }

  String _formatContextBadge(int tokens) {
    if (tokens >= 1000000 && tokens % 1000000 == 0) {
      return '${tokens ~/ 1000000}M';
    }
    if (tokens >= 1024 && tokens % 1024 == 0) {
      return '${tokens ~/ 1024}K';
    }
    if (tokens >= 1000 && tokens % 1000 == 0) {
      return '${tokens ~/ 1000}k';
    }
    return '$tokens';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return ModelEditorScaffold(
        key: _editor,
        title: widget.duplicate
            ? s.text('复制为新供应商', 'Duplicate Provider')
            : widget.provider == null
            ? s.text('添加供应商', 'Add Provider')
            : s.text('编辑供应商', 'Edit Provider'),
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
                child: Text(s.text('重新读取', 'Reload')),
              ),
            if (widget.provider == null && !widget.duplicate) ...[
              ModelProviderPresetStrip(viewModel: _model),
              const SizedBox(height: 16),
            ],
            ModelConnectionForm(
              viewModel: _model,
              nameFocus: _nameFocus,
              addressFocus: _addressFocus,
              keyFocus: _keyFocus,
            ),
            if (widget.connectionTester != null) ...[
              const SizedBox(height: 12),
              ModelConnectionTestPanel(viewModel: _model),
            ],
            const SizedBox(height: 8),
            FoldedFields(
              title: s.text('高级', 'Advanced'),
              toggleKey: const Key('provider-advanced'),
              open: _advancedOpen,
              onToggle: () => setState(() => _advancedOpen = !_advancedOpen),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ModelThinkingControls(viewModel: _model),
                  const SizedBox(height: 20),
                  ModelDefaultUserAgentSelector(viewModel: _model),
                  const SizedBox(height: 20),
                  ModelRequestTimeoutField(
                    viewModel: _model,
                    focusNode: _timeoutFocus,
                  ),
                  const SizedBox(height: 20),
                  ModelRequestHeaders(viewModel: _model),
                  const SizedBox(height: 16),
                  ModelExtraBodyField(
                    viewModel: _model,
                    focusNode: _bodyFocus,
                    rejectedSaves: _bodyRejections,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 4,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    Text(
                      s.text('已添加模型', 'Added Models'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '${_model.modelIds.length}/${ModelConfigurationValidation.maxModels}',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  key: const Key('provider-add-models'),
                  onPressed: _model.saving ? null : _add,
                  icon: const Icon(Icons.playlist_add_rounded, size: 18),
                  label: Text(s.text('从目录多选', 'Pick from catalog')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ModelIdSearchField(viewModel: _model),
            const SizedBox(height: 10),
            ModelConnectionFailureNotice(message: _model.modelsError),
            if (_model.modelIds.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    s.text(
                      '尚未添加模型，可在上方输入或搜索添加。',
                      'No models added yet. Type or search above to add.',
                    ),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (index, id) in _model.modelIds.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      ListTile(
                        contentPadding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          2,
                          8,
                          2,
                        ),
                        onTap: _model.saving
                            ? null
                            : () => _editModelOverrides(id),
                        title: Text(
                          id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: switch (_model.modelContextTokensFor(id)) {
                          final ctx? => Text(
                            s.text(
                              '上下文 ${_formatContextBadge(ctx)} tokens',
                              'Context ${_formatContextBadge(ctx)} tokens',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                          null => null,
                        },
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            NyxOptionChip(
                              key: ValueKey('provider-model-streaming-$id'),
                              label: _model.isModelStreaming(id)
                                  ? s.text('流式', 'Stream')
                                  : s.text('非流式', 'Non-stream'),
                              selected:
                                  _model.hasModelStreamingOverride(id) ||
                                  !_model.isModelStreaming(id),
                              compact: true,
                              onTap: _model.saving
                                  ? null
                                  : () => _model.toggleModelStreaming(id),
                            ),
                            IconButton(
                              key: ValueKey('provider-model-settings-$id'),
                              tooltip: s.text('模型高级设置', 'Model settings'),
                              onPressed: _model.saving
                                  ? null
                                  : () => _editModelOverrides(id),
                              icon: Icon(
                                Icons.tune_rounded,
                                size: 19,
                                color: _model.modelContextTokensFor(id) != null
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            IconButton(
                              tooltip: s.text('删除模型', 'Delete model'),
                              onPressed: _model.saving
                                  ? null
                                  : () => _remove(id),
                              icon: Icon(
                                Icons.remove_circle_outline,
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}
