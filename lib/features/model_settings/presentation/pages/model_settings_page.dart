// 组装模型、路由和供应商三类列表与按用途分配入口，显式提交当前目标与安全删除关联更新。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import '../widgets/model_context_budget_dialog.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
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

  String get _modelSetupAction =>
      switch (_model.configuration.providers.length) {
        0 => '添加供应商',
        1 => '添加模型',
        _ => '管理供应商',
      };

  Future<void> _prepareModels() async {
    final providers = _model.configuration.providers;
    if (providers.length > 1) {
      _tabs.animateTo(2);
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
        builder: (context, _) => PopScope(
          canPop: !_model.busy,
          child: AlertDialog(
            title: const Text('导入模型配置？'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400, maxHeight: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '将新增 ${preview.providers.length} 个供应商和 ${preview.groups.length} 个路由组，不会覆盖现有配置；导入后请填写 API Key。',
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
                                trailing: const ModelStatusBadge(label: '路由'),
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
                child: const Text('取消'),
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
                child: Text(_model.error == null ? '确认导入' : '重试'),
              ),
            ],
          ),
        ),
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

  Future<void> _editContextBudget() async {
    if (_opening || _model.busy || !_model.loaded) return;
    _opening = true;
    try {
      final saved = await showDialog<ModelConfiguration>(
        context: context,
        builder: (_) => ModelContextBudgetDialog(model: _model),
      );
      if (mounted && saved != null) widget.onChanged?.call(saved);
    } finally {
      _opening = false;
    }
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

  Widget _purposeEntry() {
    final assigned = _model.configuration.purposeTargets.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: const Key('model-settings-purposes'),
          leading: const Icon(Icons.call_split_rounded),
          title: const Text('按用途分配模型'),
          subtitle: Text(
            assigned == 0 ? '摘要、翻译、后台决策沿用主模型' : '已单独指定 $assigned 项',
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
      title: '清除当前选择？',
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
      title: '删除供应商？',
      affectsCurrent: affects,
      remaining: remaining,
      message:
          '将删除「${provider.name}」及其 ${provider.modelIds.length} 个模型，此操作无法撤销。',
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
      title: '删除路由？',
      affectsCurrent: affects,
      remaining: remaining,
      message: '将删除路由组「${group.name}」，不影响底层供应商模型。',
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

  Widget _targets() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final choices = configuredTargets(_model.configuration);
    final visible = choices
        .where((choice) => choice.matches(_search.text))
        .toList();
    if (choices.isEmpty) {
      return _empty('还没有模型', _modelSetupAction, () => _prepareModels());
    }
    final sections = <({String title, List<ModelChoice<ModelTarget>> items})>[];
    String? previousGroup;
    for (final choice in visible) {
      final group = choice.providerId ?? 'routing-groups';
      if (group != previousGroup) {
        sections.add((
          title: choice.providerId == null ? '路由组' : choice.source,
          items: [choice],
        ));
        previousGroup = group;
      } else {
        sections.last.items.add(choice);
      }
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: NyxSearchCapsule(
            fieldKey: const Key('model-settings-search'),
            controller: _search,
            hintText: '搜索模型或路由',
            hasQuery: _search.text.isNotEmpty,
            onClear: () => setState(_search.clear),
            onChanged: (_) => setState(() {}),
          ),
        ),
        if (_model.configuration.currentTarget == null)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: NyxNoticeBanner(
              informational: true,
              icon: Icons.touch_app_outlined,
              message: '已添加模型，点击下方任意一项的“使用”即可设为当前模型。',
            ),
          ),
        if (_model.configuration.currentTarget != null &&
            _search.text.isEmpty)
          _purposeEntry(),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '没有匹配模型或路由',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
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
                              for (final (i, choice)
                                  in section.items.indexed) ...[
                                if (i > 0) const Divider(height: 1),
                                ModelChoiceTile(
                                  choice: choice,
                                  showSource: false,
                                  selected:
                                      choice.value ==
                                      _model.configuration.currentTarget,
                                  useActionLabel:
                                      _model.configuration.currentTarget == null
                                          ? '使用'
                                          : null,
                                  onTap: _model.busy
                                      ? null
                                      : () => _notify(
                                          _model.select(choice.value),
                                        ),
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
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => PopScope<void>(
      canPop: !_model.saving,
      child: NyxPageScaffold(
        title: '模型配置',
        actions: [
          IconButton(
            tooltip: '默认上下文窗口',
            onPressed: _model.busy || !_model.loaded ? null : _editContextBudget,
            icon: const Icon(Icons.tune_rounded),
          ),
          if (_tabs.index > 0)
            IconButton(
              key: const Key('model-settings-add'),
              tooltip: _tabs.index == 1
                  ? (_hasModels ? '添加路由' : _modelSetupAction)
                  : '添加供应商',
              onPressed: _model.busy || !_model.loaded
                  ? null
                  : () => _open(routing: _tabs.index == 1),
              icon: const Icon(Icons.add_rounded),
            ),
          if (widget.exchange != null)
            PopupMenuButton<bool>(
              tooltip: '交换模型配置',
              icon: const Icon(Icons.swap_horiz_rounded),
              enabled: !_model.busy && _model.loaded,
              onSelected: (importing) => importing
                  ? _importConfiguration()
                  : _model.exportConfiguration(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('导入配置')),
                PopupMenuItem(value: false, child: Text('导出配置')),
              ],
            ),
          if (_tabs.index == 0 && _model.configuration.currentTarget != null)
            PopupMenuButton<String>(
              key: const Key('model-settings-actions'),
              tooltip: '模型操作',
              icon: const Icon(Icons.more_vert_rounded),
              enabled: !_model.busy,
              popUpAnimationStyle: AnimationStyle.noAnimation,
              onSelected: (_) => _clearCurrent(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'clear', child: Text('清除当前选择')),
              ],
            ),
        ],
        body: Column(
          children: [
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: '模型'),
                Tab(text: '路由'),
                Tab(text: '供应商'),
              ],
            ),
            if (_model.busy)
              const LinearProgressIndicator(semanticsLabel: '正在处理模型配置'),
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
                      child: const Text('重新读取'),
                    ),
                  ],
                ),
              ),
            if (_model.loaded)
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    _targets(),
                    _model.configuration.groups.isEmpty
                        ? _hasModels
                              ? _empty(
                                  '还没有路由',
                                  '添加路由',
                                  () => _open(routing: true),
                                )
                              : _empty(
                                  '先添加模型，再创建路由',
                                  _modelSetupAction,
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
                    _model.configuration.providers.isEmpty
                        ? _empty('还没有供应商', '添加供应商', () => _open())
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
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
