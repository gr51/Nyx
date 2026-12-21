// 提供共享多选器，目录仅显式获取，手填与勾选暂存在弹窗内直到确认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/services/model_configuration_validation.dart';
import '../view_models/model_connection_feedback.dart';
import '../view_models/model_provider_view_model.dart';
import 'model_choices.dart';
import 'model_connection_failure_notice.dart';
import 'model_picker_scaffold.dart';

AnimationStyle? modelDialogAnimation(BuildContext context) =>
    NyxMotion.reduced(context) ? AnimationStyle.noAnimation : null;

Future<List<String>?> showModelCatalog(
  BuildContext context, {
  required ModelProviderViewModel viewModel,
  required int endpointRevision,
}) => showDialog<List<String>>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (_) => _ModelPicker<String>(
    title: NyxStrings.tr(context, '添加模型', 'Add Models'),
    choices: () => [
      for (final id in viewModel.catalog)
        ModelChoice(value: id, label: id, keyValue: 'catalog-model:$id'),
    ],
    excluded: viewModel.modelIds.toSet(),
    limit: ModelConfigurationValidation.maxModels,
    current: () => viewModel.endpointRevision == endpointRevision,
    provider: viewModel,
    manual: ModelConnectionValidation.normalizeModelId,
  ),
);

Future<List<ModelReference>?> showMemberPicker(
  BuildContext context, {
  required List<ModelChoice<ModelReference>> choices,
  required List<ModelReference> selected,
}) => showDialog<List<ModelReference>>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (_) => _ModelPicker<ModelReference>(
    title: NyxStrings.tr(context, '添加成员', 'Add Members'),
    choices: () => choices,
    excluded: selected.toSet(),
    limit: ModelConfigurationValidation.maxMembers,
  ),
);

class _ModelPicker<T> extends StatefulWidget {
  const _ModelPicker({
    required this.title,
    required this.choices,
    required this.excluded,
    required this.limit,
    this.current,
    this.provider,
    this.manual,
  });
  final String title;
  final List<ModelChoice<T>> Function() choices;
  final Set<T> excluded;
  final int limit;
  final bool Function()? current;
  final ModelProviderViewModel? provider;
  final T Function(String)? manual;

  @override
  State<_ModelPicker<T>> createState() => _ModelPickerState<T>();
}

class _ModelPickerState<T> extends State<_ModelPicker<T>> {
  final _search = TextEditingController();
  final _selected = <T, ModelChoice<T>>{};
  final _manualChoices = <T, ModelChoice<T>>{};
  String? _error;

  bool get _current => widget.current?.call() ?? true;
  bool get _full => widget.excluded.length + _selected.length >= widget.limit;

  @override
  void initState() {
    super.initState();
    widget.provider?.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.provider?.removeListener(_changed);
    widget.provider?.cancelCatalogFetch();
    _search.dispose();
    super.dispose();
  }

  void _toggle(ModelChoice<T> choice) {
    if (!_current) return;
    final s = NyxStrings.of(context);
    setState(() {
      if (_selected.containsKey(choice.value)) {
        _selected.remove(choice.value);
      } else if (_full) {
        _error = s.text(
          '最多添加 ${widget.limit} 个模型。',
          'Up to ${widget.limit} models allowed.',
        );
        return;
      } else {
        _selected[choice.value] = choice;
      }
      _error = null;
    });
  }

  void _addManual() {
    if (!_current || widget.manual == null) return;
    final s = NyxStrings.of(context);
    try {
      final raw = _search.text.trim();
      final value = widget.manual!(raw);
      setState(() {
        if (widget.excluded.contains(value)) {
          _error = s.text('此模型已添加。', 'This model is already added.');
          return;
        }
        if (!_selected.containsKey(value) && _full) {
          _error = s.text(
            '最多添加 ${widget.limit} 个模型。',
            'Up to ${widget.limit} models allowed.',
          );
          return;
        }
        final choice = ModelChoice(
          value: value,
          label: raw,
          keyValue: 'catalog-manual:$value',
        );
        _manualChoices[value] = _selected[value] = choice;
        _search.clear();
        _error = null;
      });
    } on ModelConnectionFailure catch (error) {
      setState(() => _error = error.message);
    }
  }

  List<ModelChoice<T>> _visibleChoices() {
    if (!_current) return const [];
    // Keep explicit picks across refresh, even if a new response omits them.
    final choices = {
      for (final choice in widget.choices())
        if (!widget.excluded.contains(choice.value)) choice.value: choice,
      ..._manualChoices,
      ..._selected,
    };
    return choices.values
        .where((choice) => choice.matches(_search.text))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final provider = widget.provider;
    final current = _current;
    final choices = _visibleChoices();
    final typed = _search.text.trim();
    final hasManual = widget.manual != null;
    return ModelPickerScaffold(
      title: widget.title,
      selectedCount: _selected.length,
      onCancel: () => Navigator.of(context).pop(),
      onConfirm: current && _selected.isNotEmpty
          ? () => Navigator.of(context).pop(_selected.keys.toList())
          : null,
      search: TextField(
        key: const Key('model-picker-search'),
        controller: _search,
        decoration: InputDecoration(
          labelText: hasManual
              ? s.text('模型 ID / 搜索模型', 'Model ID / Search')
              : s.text('搜索模型', 'Search models'),
          hintText: hasManual
              ? s.text(
                  '输入关键词过滤，或手输 ID 点 + 添加',
                  'Filter by keyword, or type an ID and tap + to add',
                )
              : null,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: hasManual && typed.isNotEmpty
              ? IconButton(
                  key: const Key('model-picker-add-manual'),
                  tooltip: s.text('添加 ID', 'Add ID'),
                  onPressed: current ? _addManual : null,
                  icon: const Icon(Icons.add_rounded),
                )
              : null,
        ),
        onChanged: (_) => setState(() {
          if (_error != null) _error = null;
        }),
        onSubmitted: hasManual && typed.isNotEmpty ? (_) => _addManual() : null,
        autocorrect: false,
        enableSuggestions: false,
      ),
      body: CustomScrollView(
        key: const Key('model-picker-list'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (provider != null) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        key: const Key('model-picker-fetch'),
                        onPressed:
                            current && !provider.fetching && !provider.saving
                            ? () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                provider.fetchModels(refresh: true);
                              }
                            : null,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(
                          provider.hasCatalog
                              ? s.text('刷新目录', 'Refresh catalog')
                              : s.text('获取目录', 'Fetch catalog'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (provider.fetching) ...[
                      LinearProgressIndicator(
                        semanticsLabel: s.text('正在获取目录', 'Fetching catalog'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    ModelConnectionFailureNotice(
                      message: provider.catalogError,
                    ),
                  ],
                  ModelConnectionFailureNotice(
                    message: current
                        ? _error
                        : s.text(
                            '连接已更改，请关闭后重新选择。',
                            'Connection changed. Close and reopen to select.',
                          ),
                  ),
                  if (current &&
                      choices.isEmpty &&
                      provider?.fetching != true &&
                      (provider == null || provider.hasCatalog))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        _search.text.trim().isEmpty
                            ? s.text('没有可添加的模型', 'No models available to add')
                            : s.text(
                                '没有匹配模型，可直接点上方 + 添加',
                                'No matching models; tap + above to add directly',
                              ),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 16),
            sliver: SliverList.separated(
              itemCount: choices.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, indent: 20, endIndent: 20),
              itemBuilder: (context, index) {
                final choice = choices[index];
                return ModelChoiceTile<T>(
                  choice: choice,
                  selected: _selected.containsKey(choice.value),
                  multiple: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 2,
                  ),
                  onTap: () => _toggle(choice),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
