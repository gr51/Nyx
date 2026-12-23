// 组装模型、路由和供应商三类列表与按用途分配入口，显式提交当前目标与安全删除关联更新。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/repositories/model_configuration_exchange_repository.dart';
import '../../domain/repositories/model_connection_tester.dart';
import '../view_models/model_settings_view_model.dart';
import '../widgets/model_choices.dart';
import '../widgets/model_connection_failure_notice.dart';
import '../widgets/model_delete_dialog.dart';
import '../widgets/model_editor_scaffold.dart';
import '../widgets/model_management_lists.dart';
import '../widgets/model_override_sheet.dart';
import 'model_provider_page.dart';
import 'model_purpose_page.dart';
import 'model_routing_page.dart';

class ModelSettingsPage extends StatefulWidget {
  const ModelSettingsPage({
    super.key,
    required this.repository,
    this.exchange,
    this.connectionTester,
    this.onChanged,
  });
  final ModelConnectionRepository repository;
  final ModelConfigurationExchangeRepository? exchange;
  final ModelConnectionTester? connectionTester;
  final ValueChanged<ModelConfiguration>? onChanged;
  @override
  State<ModelSettingsPage> createState() => _ModelSettingsPageState();
}

class _ModelSettingsPageState extends State<ModelSettingsPage>
    with SingleTickerProviderStateMixin {
  late final _repository = widget.repository;
  late final _model = ModelSettingsViewModel(
    repository: _repository,
    exchange: widget.exchange,
  );
  late final _tabs = TabController(length: 3, vsync: this)
    ..addListener(_tabChanged);
  final _search = TextEditingController();
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    unawaited(_model.load());
  }

  void _tabChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _notify(Future<ModelConfiguration?> operation) async {
    final saved = await operation;
    if (mounted && saved != null) widget.onChanged?.call(saved);
  }

  bool get _hasModels => configuredModels(_model.configuration).isNotEmpty;

  String _modelSetupAction(NyxStrings s) =>
      switch (_model.configuration.providers.length) {
        0 => s.text('添加供应商', 'Add provider'),
        1 => s.text('添加模型', 'Add model'),
        _ => s.text('管理供应商', 'Manage providers'),
      };

  Future<void> _prepareModels() async {
    final providers = _model.configuration.providers;
    if (providers.length > 1) {
      _tabs.animateTo(0);
    } else {
      await _open(provider: providers.isEmpty ? null : providers.single);
    }
  }

  Future<void> _importConfiguration() async {
    await _model.pickImport();
    if (!mounted || _model.preview == null) {
      if (mounted && _model.error != null) _showExchangeError(_model.error!);
      return;
    }
    final preview = _model.preview!;
    final saved = await showDialog<ModelConfiguration>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ListenableBuilder(
        listenable: _model,
        builder: (context, _) {
          final s = NyxStrings.of(context);
          return PopScope(
            canPop: !_model.busy,
            child: AlertDialog(
              title: Text(s.text('导入模型配置？', 'Import model configuration?')),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400, maxHeight: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.text(
                        '将新增 ${preview.providers.length} 个供应商和 ${preview.groups.length} 个路由组，不会覆盖现有配置；导入后请填写 API Key。',
                        'Will add ${preview.providers.length} provider(s) and ${preview.groups.length} routing group(s) without overwriting existing ones. Enter API keys after import.',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Flexible(
                      child: Material(
                        color: Theme.of(context).colorScheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final (i, provider)
                                  in preview.providers.indexed) ...[
                                if (i > 0) const Divider(height: 1),
                                ListTile(
                                  title: Text(
                                    provider.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    provider.baseUrl,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  dense: true,
                                ),
                              ],
                              for (final (i, group)
                                  in preview.groups.indexed) ...[
                                if (i > 0 || preview.providers.isNotEmpty)
                                  const Divider(height: 1),
                                ListTile(
                                  title: Text(
                                    group.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: ModelStatusBadge(
                                    label: s.text('路由', 'Route'),
                                  ),
                                  dense: true,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_model.error case final reason?) ...[
                      const SizedBox(height: 10),
                      Text(
                        reason,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: _model.busy
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: _model.busy
                      ? null
                      : () async {
                          final result = await _model.confirmImport();
                          if (result != null && context.mounted) {
                            Navigator.of(context).pop(result);
                          }
                        },
                  child: Text(
                    _model.error == null
                        ? s.text('确认导入', 'Confirm import')
                        : s.retry,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (saved != null) {
      widget.onChanged?.call(saved);
    } else {
      _model.cancelImport();
    }
  }

  void _showExchangeError(String message) {
    showNyxNotice(context, message, isError: true);
  }

  Future<void> _showExchangeSheet() async {
    if (_opening || _model.busy || !_model.loaded) return;
    final s = NyxStrings.of(context);
    final importing = await showNyxActionSheet<bool>(
      context: context,
      title: s.text('导入与导出配置', 'Import & Export Config'),
      actions: [
        NyxSheetAction(
          value: true,
          label: s.text('导入配置', 'Import config'),
          subtitle: s.text(
            '从配置文件追加供应商与路由（不含密钥）',
            'Append providers and routes from a file (without keys)',
          ),
          icon: Icons.file_download_outlined,
        ),
        NyxSheetAction(
          value: false,
          label: s.text('导出配置', 'Export config'),
          subtitle: s.text(
            '将当前模型配置保存为文件',
            'Save current model configuration to a file',
          ),
          icon: Icons.file_upload_outlined,
        ),
      ],
    );
    if (!mounted || importing == null) return;
    if (importing) {
      await _importConfiguration();
    } else {
      await _model.exportConfiguration();
    }
  }

  Future<void> _editModelOverrides(ModelReference reference) async {
    if (_opening || _model.busy || !_model.loaded) return;
    final provider = _model.configuration.provider(reference.providerId);
    if (provider == null) return;
    _opening = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final draft = await showModelOverrideSheet(
        context,
        modelId: reference.modelId,
        providerStreaming: provider.streaming,
        currentStreamingOverride: provider.modelStreaming[reference.modelId],
        currentContextTokens: provider.contextTokensFor(reference.modelId),
        globalContextTokens: _model.configuration.contextTokens,
      );
      if (!mounted || draft == null) return;
      await _notify(
        _model.updateModelOverrides(
          reference,
          streamingOverride: draft.streamingOverride,
          contextTokens: draft.contextTokens,
        ),
      );
    } finally {
      _opening = false;
    }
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

  String? _modelOverrideSummary(ModelReference reference, NyxStrings s) {
    final provider = _model.configuration.provider(reference.providerId);
    if (provider == null) return null;
    final parts = <String>[];
    final contextTokens = provider.contextTokensFor(reference.modelId);
    if (contextTokens != null) {
      parts.add(
        s.text(
          '上下文 ${_formatContextBadge(contextTokens)}',
          'Context ${_formatContextBadge(contextTokens)}',
        ),
      );
    }
    final streamingOverride = provider.modelStreaming[reference.modelId];
    if (streamingOverride != null) {
      parts.add(
        streamingOverride
            ? s.text('流式', 'Stream')
            : s.text('非流式', 'Non-stream'),
      );
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  bool _hasModelOverrides(ModelReference reference) {
    final provider = _model.configuration.provider(reference.providerId);
    if (provider == null) return false;
    return provider.contextTokensFor(reference.modelId) != null ||
        provider.modelStreaming.containsKey(reference.modelId);
  }

  Future<void> _openPurposes() async {
    if (_opening || _model.busy || !_model.loaded) return;
    _opening = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              ModelPurposePage(model: _model, onChanged: widget.onChanged),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  Widget _purposeEntry(NyxStrings s) {
    final assigned = _model.configuration.purposeTargets.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: const Key('model-settings-purposes'),
          leading: const Icon(Icons.call_split_rounded),
          title: Text(s.text('按用途分配模型', 'Assign models by purpose')),
          subtitle: assigned == 0
              ? null
              : Text(
                  s.text('已单独指定 $assigned 项', '$assigned custom assignment(s)'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _model.busy ? null : _openPurposes,
        ),
      ),
    );
  }

  Future<void> _clearCurrent() async {
    final result = await confirmModelDeletion(
      context,
      title: NyxStrings.tr(context, '清除当前选择？', 'Clear current selection?'),
      affectsCurrent: false,
      remaining: _model.configuration,
      clearOnly: true,
    );
    if (mounted && result != null) await _notify(_model.select(null));
  }

  Future<void> _open({
    ModelProvider? provider,
    ModelRoutingGroup? group,
    bool routing = false,
    bool duplicate = false,
  }) async {
    if (_opening || _model.busy || !_model.loaded) return;
    if (routing && group == null && !_hasModels) {
      return _prepareModels();
    }
    _opening = true;
    final result = await Navigator.of(context).push<ModelEditorResult>(
      MaterialPageRoute(
        builder: (_) => routing
            ? ModelRoutingPage(
                repository: _repository,
                configuration: _model.configuration,
                group: group,
                duplicate: duplicate,
              )
            : ModelProviderPage(
                repository: _repository,
                configuration: _model.configuration,
                connectionTester: widget.connectionTester,
                provider: provider,
                duplicate: duplicate,
              ),
      ),
    );
    _opening = false;
    if (!mounted) return;
    if (result?.configuration case final value?) widget.onChanged?.call(value);
    await _model.load();
    if (!mounted) return;
    if (result?.editGroupId case final id?) {
      final referenced = _model.configuration.group(id);
      if (referenced != null) await _open(group: referenced, routing: true);
    }
  }

  Future<void> _deleteProvider(ModelProvider provider) async {
    final configuration = _model.configuration;
    final groups = configuration.groups
        .where(
          (group) => group.members.any((ref) => ref.providerId == provider.id),
        )
        .toList();
    if (groups.isNotEmpty) {
      final id = await showModelReferences(context, groups);
      if (mounted && id != null) {
        await _open(group: configuration.group(id), routing: true);
      }
      return;
    }
    final affects = switch (configuration.currentTarget) {
      DirectModelTarget(:final reference) =>
        reference.providerId == provider.id,
      _ => false,
    };
    final remaining = configuration.removeProvider(provider.id);
    final deletion = await confirmModelDeletion(
      context,
      title: NyxStrings.tr(context, '删除供应商？', 'Delete provider?'),
      affectsCurrent: affects,
      remaining: remaining,
      message: NyxStrings.tr(
        context,
        '将删除「${provider.name}」及其 ${provider.modelIds.length} 个模型，此操作无法撤销。',
        'Will delete "${provider.name}" and its ${provider.modelIds.length} model(s). This cannot be undone.',
      ),
    );
    if (mounted && deletion != null) {
      await _notify(
        _model.commit(
          affects ? remaining.select(deletion.replacement) : remaining,
        ),
      );
    }
  }

  Future<void> _deleteGroup(ModelRoutingGroup group) async {
    final configuration = _model.configuration;
    final remaining = configuration.removeGroup(group.id);
    final affects = configuration.currentTarget == RoutingModelTarget(group.id);
    final deletion = await confirmModelDeletion(
      context,
      title: NyxStrings.tr(context, '删除路由？', 'Delete route?'),
      affectsCurrent: affects,
      remaining: remaining,
      message: NyxStrings.tr(
        context,
        '将删除路由组「${group.name}」，不影响底层供应商模型。',
        'Will delete routing group "${group.name}". Underlying provider models are unaffected.',
      ),
    );
    if (mounted && deletion != null) {
      await _notify(
        _model.commit(
          affects ? remaining.select(deletion.replacement) : remaining,
        ),
      );
    }
  }

  @override
  void dispose() {
    _model.dispose();
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  Widget _empty(String text, String action, VoidCallback onTap) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          FilledButton(onPressed: onTap, child: Text(action)),
        ],
      ),
    ),
  );

  Widget _targets(NyxStrings s) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final choices = configuredTargets(_model.configuration, s);
    final visible = choices
        .where((choice) => choice.matches(_search.text))
        .toList();
    if (choices.isEmpty) {
      return _empty(
        s.text('还没有模型', 'No models yet'),
        _modelSetupAction(s),
        () => _prepareModels(),
      );
    }
    final sections = <({String title, List<ModelChoice<ModelTarget>> items})>[];
    String? previousGroup;
    for (final choice in visible) {
      final group = choice.providerId ?? 'routing-groups';
      if (group != previousGroup) {
        sections.add((
          title: choice.providerId == null
              ? s.text('路由组', 'Routing Groups')
              : choice.source,
          items: [choice],
        ));
        previousGroup = group;
      } else {
        sections.last.items.add(choice);
      }
    }
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: NyxSearchCapsule(
              fieldKey: const Key('model-settings-search'),
              controller: _search,
              hintText: s.text('搜索模型或路由', 'Search models or routes'),
              hasQuery: _search.text.isNotEmpty,
              onClear: () => setState(_search.clear),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        if (_search.text.isEmpty)
          SliverToBoxAdapter(child: _purposeEntry(s)),
        if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  s.text('没有匹配模型或路由', 'No matching models or routes'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            sliver: SliverList.separated(
              itemCount: sections.length,
              separatorBuilder: (_, _) => const SizedBox(height: 16),
              itemBuilder: (context, index) {
                final section = sections[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text(
                        section.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final (i, choice) in section.items.indexed) ...[
                            if (i > 0) const Divider(height: 1),
                            Builder(
                              builder: (context) {
                                final direct = choice.value is DirectModelTarget
                                    ? (choice.value as DirectModelTarget)
                                          .reference
                                    : null;
                                return ModelChoiceTile(
                                  choice: choice,
                                  showSource: false,
                                  subtitleText: direct == null
                                      ? null
                                      : _modelOverrideSummary(direct, s),
                                  contentPadding: direct != null
                                      ? const EdgeInsetsDirectional.fromSTEB(
                                          16,
                                          2,
                                          8,
                                          2,
                                        )
                                      : null,
                                  selected:
                                      choice.value ==
                                      _model.configuration.currentTarget,
                                  useActionLabel:
                                      _model.configuration.currentTarget == null
                                      ? s.text('使用', 'Use')
                                      : null,
                                  onClearSelection:
                                      !_model.busy &&
                                          choice.value ==
                                              _model.configuration.currentTarget
                                      ? _clearCurrent
                                      : null,
                                  hasCustomConfig:
                                      direct != null &&
                                      _hasModelOverrides(direct),
                                  onConfigure: direct == null || _model.busy
                                      ? null
                                      : () => _editModelOverrides(direct),
                                  onTap: _model.busy
                                      ? null
                                      : () =>
                                            _notify(_model.select(choice.value)),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return PopScope<void>(
        canPop: !_model.saving,
        child: NyxPageScaffold(
          title: s.text('模型配置', 'Model Settings'),
          actions: [
            if (_tabs.index != 1)
              IconButton(
                key: const Key('model-settings-add'),
                tooltip: _tabs.index == 2
                    ? (_hasModels
                          ? s.text('添加路由', 'Add route')
                          : _modelSetupAction(s))
                    : s.text('添加供应商', 'Add provider'),
                onPressed: _model.busy || !_model.loaded
                    ? null
                    : () => _open(routing: _tabs.index == 2),
                icon: const Icon(Icons.add_rounded),
              ),
            if (widget.exchange != null)
              IconButton(
                key: const Key('model-settings-exchange'),
                tooltip: s.text('导入与导出配置', 'Import / export configuration'),
                icon: const Icon(Icons.swap_horiz_rounded),
                onPressed: !_model.busy && _model.loaded
                    ? _showExchangeSheet
                    : null,
              ),
          ],
          body: Column(
            children: [
              TabBar(
                controller: _tabs,
                tabs: [
                  Tab(text: s.text('供应商', 'Providers')),
                  Tab(text: s.text('模型', 'Models')),
                  Tab(text: s.text('路由', 'Routes')),
                ],
              ),
              if (_model.busy)
                LinearProgressIndicator(
                  semanticsLabel: s.text(
                    '正在处理模型配置',
                    'Processing model configuration',
                  ),
                ),
              if (_model.error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ModelConnectionFailureNotice(message: _model.error),
                      TextButton(
                        key: const Key('connection-retry-load'),
                        onPressed: _model.busy ? null : _model.load,
                        child: Text(s.text('重新读取', 'Reload')),
                      ),
                    ],
                  ),
                ),
              if (_model.loaded)
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _model.configuration.providers.isEmpty
                          ? _empty(
                              s.text('还没有供应商', 'No providers yet'),
                              s.text('添加供应商', 'Add provider'),
                              () => _open(),
                            )
                          : ModelProviderList(
                              providers: _model.configuration.providers,
                              busy: _model.busy,
                              activeProviderId:
                                  switch (_model.configuration.currentTarget) {
                                    DirectModelTarget(:final reference) =>
                                      reference.providerId,
                                    _ => null,
                                  },
                              onEdit: (provider) => _open(provider: provider),
                              onDuplicate: (provider) =>
                                  _open(provider: provider, duplicate: true),
                              onDelete: _deleteProvider,
                            ),
                      _targets(s),
                      _model.configuration.groups.isEmpty
                          ? _hasModels
                                ? _empty(
                                    s.text('还没有路由', 'No routes yet'),
                                    s.text('添加路由', 'Add route'),
                                    () => _open(routing: true),
                                  )
                                : _empty(
                                    s.text(
                                      '先添加模型，再创建路由',
                                      'Add models before creating routes',
                                    ),
                                    _modelSetupAction(s),
                                    () => _prepareModels(),
                                  )
                          : ModelRoutingList(
                              configuration: _model.configuration,
                              busy: _model.busy,
                              onEdit: (group) =>
                                  _open(group: group, routing: true),
                              onDuplicate: (group) => _open(
                                group: group,
                                routing: true,
                                duplicate: true,
                              ),
                              onDelete: _deleteGroup,
                              onPick: (group, ref) =>
                                  _notify(_model.pickMember(group, ref)),
                            ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
