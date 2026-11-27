// 组装跨供应商路由编辑，提供拖动和按钮排序以及显式手动模型选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../view_models/model_routing_view_model.dart';
import '../widgets/model_catalog_dialog.dart';
import '../widgets/model_choices.dart';
import '../widgets/model_connection_failure_notice.dart';
import '../widgets/model_editor_scaffold.dart';
import '../widgets/model_routing_member_tile.dart';

class ModelRoutingPage extends StatefulWidget {
  const ModelRoutingPage({
    super.key,
    required this.repository,
    required this.configuration,
    this.group,
    this.duplicate = false,
  }) : assert(!duplicate || group != null);
  final ModelConnectionRepository repository;
  final ModelConfiguration configuration;
  final ModelRoutingGroup? group;
  final bool duplicate;
  @override
  State<ModelRoutingPage> createState() => _ModelRoutingPageState();
}

class _ModelRoutingPageState extends State<ModelRoutingPage> {
  late final _model = ModelRoutingViewModel(
    repository: widget.repository,
    configuration: widget.configuration,
    group: widget.group,
    duplicate: widget.duplicate,
  );
  final _nameFocus = FocusNode();
  bool _pickerOpen = false;

  Future<void> _add() async {
    if (_pickerOpen || _model.saving) return;
    _pickerOpen = true;
    try {
      final choices = configuredModels(_model.configuration);
      if (choices.isEmpty) {
        final goBack = await showDialog<bool>(
          context: context,
          animationStyle: modelDialogAnimation(context),
          builder: (context) => AlertDialog(
            title: const Text('先添加模型'),
            content: const Text('在供应商中添加模型后，再创建路由。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('继续编辑'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('返回模型配置'),
              ),
            ],
          ),
        );
        if (mounted && goBack == true) await Navigator.of(context).maybePop();
        return;
      }
      final refs = await showMemberPicker(
        context,
        choices: choices,
        selected: _model.members,
      );
      if (mounted && refs != null) _model.addMembers(refs);
    } finally {
      _pickerOpen = false;
    }
  }

  Future<ModelConfiguration?> _save() async {
    final saved = await _model.save();
    if (mounted && _model.nameError != null) _nameFocus.requestFocus();
    return saved;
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => ModelEditorScaffold(
      title: widget.duplicate
          ? '复制为新路由'
          : widget.group == null
          ? '添加路由'
          : '编辑路由',
      dirty: _model.dirty,
      saving: _model.saving,
      onSave: _save,
      body: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ModelConnectionFailureNotice(message: _model.saveError),
                  if (_model.conflict)
                    TextButton(
                      onPressed: _model.saving ? null : _reload,
                      child: const Text('重新读取'),
                    ),
                  const NyxFieldLabel('名称', required: true),
                  TextField(
                    key: const Key('routing-name'),
                    controller: _model.name,
                    focusNode: _nameFocus,
                    enabled: !_model.saving,
                    decoration: InputDecoration(
                      hintText: '填写路由组名称',
                      errorText: _model.nameError,
                      errorMaxLines: 4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  const NyxFieldLabel('策略'),
                  DropdownButtonFormField<ModelRoutingStrategy>(
                    key: ValueKey('routing-strategy-${_model.strategy.name}'),
                    initialValue: _model.strategy,
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(14),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    items: [
                      for (final strategy in ModelRoutingStrategy.values)
                        DropdownMenuItem(
                          value: strategy,
                          child: Text(routingStrategyLabel(strategy)),
                        ),
                    ],
                    onChanged: _model.saving
                        ? null
                        : (value) {
                            if (value != null) _model.setStrategy(value);
                          },
                  ),
                  if (_model.strategy == ModelRoutingStrategy.ordered) ...[
                    const SizedBox(height: 20),
                    const NyxFieldLabel('最多请求'),
                    DropdownButtonFormField<int>(
                      key: ValueKey(
                        'routing-attempts-${_model.maxAttempts}-${_model.attemptsLimit}',
                      ),
                      initialValue: _model.maxAttempts,
                      isExpanded: true,
                      borderRadius: BorderRadius.circular(14),
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      decoration: InputDecoration(
                        errorText: _model.attemptsError,
                        errorMaxLines: 4,
                      ),
                      items: [
                        for (var i = 1; i <= _model.attemptsLimit; i++)
                          DropdownMenuItem(value: i, child: Text('$i')),
                      ],
                      onChanged: _model.saving
                          ? null
                          : (value) {
                              if (value != null) _model.setMaxAttempts(value);
                            },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.info_outline_rounded,
                            size: 15,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '备用请求也可能计费',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 2,
                          children: [
                            Text(
                              '模型',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              '${_model.members.length}/8',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        key: const Key('routing-add-members'),
                        onPressed: _model.saving ? null : _add,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('添加成员'),
                      ),
                    ],
                  ),
                  ModelConnectionFailureNotice(message: _model.membersError),
                ],
              ),
            ),
          ),
          if (_model.members.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      '尚未添加成员，点击“添加成员”选择模型。',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverReorderableList(
                itemCount: _model.members.length,
                onReorderItem: _model.saving ? (_, _) {} : _model.move,
                itemBuilder: (context, index) {
                  final ref = _model.members[index];
                  final providerName =
                      _model.configuration.provider(ref.providerId)?.name ?? '';
                  final selected = _model.picked == ref;
                  return ModelRoutingMemberTile(
                    key: ValueKey(ref),
                    tileKey: ValueKey(
                      'model-member:${ref.providerId}:${ref.modelId}',
                    ),
                    modelId: ref.modelId,
                    providerName: providerName,
                    index: index,
                    manual: _model.strategy == ModelRoutingStrategy.manual,
                    selected: selected,
                    saving: _model.saving,
                    onPick: _model.strategy == ModelRoutingStrategy.manual
                        ? () => _model.pick(ref)
                        : null,
                    onMoveUp: index > 0
                        ? () => _model.move(index, index - 1)
                        : null,
                    onMoveDown: index + 1 < _model.members.length
                        ? () => _model.move(index, index + 1)
                        : null,
                    onRemove: () => _model.remove(ref),
                  );
                },
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    ),
  );
}
