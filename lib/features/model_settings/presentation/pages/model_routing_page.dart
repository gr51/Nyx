// 组装工坊路由编辑表单，说明选路策略并提供成员选择与排序。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/services/model_configuration_validation.dart';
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
          builder: (context) {
            final s = NyxStrings.of(context);
            return AlertDialog(
              title: Text(s.text('先添加模型', 'Add models first')),
              content: Text(
                s.text(
                  '在供应商中添加模型后，再创建路由。',
                  'Add models to a provider before creating a route.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(s.text('继续编辑', 'Continue editing')),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(s.text('返回模型配置', 'Back to Model Settings')),
                ),
              ],
            );
          },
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
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return ModelEditorScaffold(
        title: widget.duplicate
            ? s.text('复制为新路由', 'Duplicate Route')
            : widget.group == null
            ? s.text('添加路由', 'Add Route')
            : s.text('编辑路由', 'Edit Route'),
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
                        child: Text(s.text('重新读取', 'Reload')),
                      ),
                    TextField(
                      key: const Key('routing-name'),
                      controller: _model.name,
                      focusNode: _nameFocus,
                      enabled: !_model.saving,
                      decoration: InputDecoration(
                        label: Text(
                          s.text('路由名称 *', 'Route name *'),
                          semanticsLabel: s.text(
                            '路由名称，必填',
                            'Route name, required',
                          ),
                        ),
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        errorText: _model.nameError,
                        errorMaxLines: 4,
                      ),
                    ),
                    const SizedBox(height: 20),
                    NyxSelectField<ModelRoutingStrategy>(
                      key: const Key('routing-strategy'),
                      label: s.text('路由策略', 'Routing strategy'),
                      value: _model.strategy,
                      enabled: !_model.saving,
                      helperText: switch (_model.strategy) {
                        ModelRoutingStrategy.manual => s.text(
                          '点选下方要使用的模型。',
                          'Tap a model below to use it.',
                        ),
                        ModelRoutingStrategy.roundRobin => s.text(
                          '新回合按列表顺序轮换模型。',
                          'Rotate through models in order for each new turn.',
                        ),
                        ModelRoutingStrategy.ordered => s.text(
                          '从首位开始，遇到限流或部分服务错误时依次尝试备用模型。',
                          'Start from the first model and fall back on rate limits or service errors.',
                        ),
                      },
                      options: [
                        for (final strategy in ModelRoutingStrategy.values)
                          NyxSelectOption<ModelRoutingStrategy>(
                            value: strategy,
                            label: routingStrategyLabel(strategy, context),
                          ),
                      ],
                      onChanged: _model.saving ? null : _model.setStrategy,
                    ),
                    if (_model.strategy == ModelRoutingStrategy.ordered) ...[
                      const SizedBox(height: 20),
                      NyxSelectField<int>(
                        key: const Key('routing-attempts'),
                        label: s.text('最多请求次数', 'Max attempts'),
                        value: _model.maxAttempts,
                        enabled: !_model.saving,
                        helperText: s.text(
                          '含首次请求，备用请求也可能计费。',
                          'Includes initial request; fallback requests may also incur charges.',
                        ),
                        errorText: _model.attemptsError,
                        options: [
                          for (var i = 1; i <= _model.attemptsLimit; i++)
                            NyxSelectOption<int>(value: i, label: '$i'),
                        ],
                        onChanged: _model.saving ? null : _model.setMaxAttempts,
                      ),
                    ],
                    const SizedBox(height: 24),
                    OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      spacing: 8,
                      overflowSpacing: 4,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 2,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                s.text('路由成员', 'Route members'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            Text(
                              '${_model.members.length}/${ModelConfigurationValidation.maxMembers}',
                              semanticsLabel: s.text(
                                '已添加 ${_model.members.length} 个模型，上限 ${ModelConfigurationValidation.maxMembers} 个',
                                '${_model.members.length} of ${ModelConfigurationValidation.maxMembers} models added',
                              ),
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        TextButton.icon(
                          key: const Key('routing-add-members'),
                          onPressed: _model.saving ||
                                  _model.members.length >=
                                      ModelConfigurationValidation.maxMembers
                              ? null
                              : _add,
                          style: TextButton.styleFrom(
                            minimumSize: const Size.square(
                              kMinInteractiveDimension,
                            ),
                            visualDensity: VisualDensity.standard,
                          ),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(s.text('添加成员', 'Add members')),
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
                        s.text(
                          '尚未添加成员，点击“添加成员”选择模型。',
                          'No members yet. Tap "Add members" to select models.',
                        ),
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
    );
    },
  );
}
