// 合并模型 ID 输入、服务商目录拉取与关键字实时过滤的单一输入框组件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/services/model_configuration_validation.dart';
import '../view_models/model_connection_feedback.dart';
import '../view_models/model_provider_view_model.dart';

/// 将手动输入模型 ID 与从服务商拉取、搜索筛选合并为同一输入控件。
class ModelIdSearchField extends StatefulWidget {
  const ModelIdSearchField({
    super.key,
    required this.viewModel,
    this.onError,
  });

  final ModelProviderViewModel viewModel;
  final ValueChanged<String?>? onError;

  @override
  State<ModelIdSearchField> createState() => _ModelIdSearchFieldState();
}

class _ModelIdSearchFieldState extends State<ModelIdSearchField> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _dropdownOpen = false;
  int? _fetchedRevision;
  String? _localError;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  ModelProviderViewModel get _model => widget.viewModel;

  void _setError(String? message) {
    if (_localError != message) {
      setState(() => _localError = message);
    }
    widget.onError?.call(message);
  }

  Future<void> _fetchCatalog({bool openPanel = true}) async {
    if (_model.saving || _model.fetching) return;
    if (openPanel && !_dropdownOpen) {
      setState(() => _dropdownOpen = true);
    }
    _fetchedRevision = _model.endpointRevision;
    await _model.fetchModels(refresh: _model.hasCatalog);
    if (mounted) setState(() {});
  }

  void _toggleDropdown() {
    if (_model.saving) return;
    final next = !_dropdownOpen;
    setState(() => _dropdownOpen = next);
    if (next &&
        (_fetchedRevision != _model.endpointRevision ||
            (!_model.hasCatalog &&
                _model.catalogError == null &&
                !_model.fetching))) {
      _fetchCatalog(openPanel: false);
    }
  }

  void _addModel(String raw, {bool clearInput = true}) {
    if (_model.saving) return;
    final s = NyxStrings.of(context);
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _setError(s.text('请输入模型 ID。', 'Enter a model ID.'));
      return;
    }
    if (_model.modelIds.length >= ModelConfigurationValidation.maxModels) {
      _setError(
        s.text(
          '最多添加 ${ModelConfigurationValidation.maxModels} 个模型。',
          'Up to ${ModelConfigurationValidation.maxModels} models allowed.',
        ),
      );
      return;
    }
    try {
      final normalized = ModelConnectionValidation.normalizeModelId(trimmed);
      if (_model.modelIds.contains(normalized)) {
        _setError(
          s.text('模型「$normalized」已添加。', 'Model "$normalized" is already added.'),
        );
        return;
      }
      _setError(null);
      _model.addModels(
        [normalized],
        expectedRevision: _model.endpointRevision,
      );
      if (clearInput) {
        _controller.clear();
        setState(() {});
      }
    } on ModelConnectionFailure catch (error) {
      _setError(error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final catalogStale = _fetchedRevision != _model.endpointRevision;
    final catalog = catalogStale ? const <String>[] : _model.catalog;
    final query = _controller.text.trim();
    final lower = query.toLowerCase();
    final filtered = [
      for (final id in catalog)
        if (lower.isEmpty || id.toLowerCase().contains(lower)) id,
    ];
    final canAddTyped = query.isNotEmpty && !_model.modelIds.contains(query);
    final hasCatalog = catalog.isNotEmpty && !catalogStale;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NyxFieldLabel(s.text('模型 ID / 搜索模型', 'Model ID / Search')),
        TextField(
          key: const Key('provider-model-id-input'),
          controller: _controller,
          focusNode: _focusNode,
          enabled: !_model.saving,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onChanged: (value) {
            if (_localError != null) _localError = null;
            if (hasCatalog && value.trim().isNotEmpty && !_dropdownOpen) {
              _dropdownOpen = true;
            }
            setState(() {});
          },
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              _addModel(value);
            }
          },
          decoration: InputDecoration(
            hintText: s.text(
              '输入模型 ID，或点右侧按钮拉取并搜索目录',
              'Enter model ID, or tap right button to fetch catalog',
            ),
            errorText: _localError,
            errorMaxLines: 2,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (query.isNotEmpty)
                  IconButton(
                    key: const Key('provider-model-id-add'),
                    tooltip: s.text('添加此模型', 'Add this model'),
                    onPressed: _model.saving ? null : () => _addModel(query),
                    icon: Icon(
                      Icons.add_circle_outline_rounded,
                      size: 20,
                      color: nyx.accent,
                    ),
                  ),
                if (_model.fetching)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    key: const Key('provider-model-catalog-fetch'),
                    tooltip: hasCatalog
                        ? s.text('刷新模型列表', 'Refresh model list')
                        : s.text('获取模型列表', 'Fetch model list'),
                    onPressed: _model.saving ? null : () => _fetchCatalog(),
                    icon: Icon(
                      hasCatalog
                          ? Icons.refresh_rounded
                          : Icons.cloud_download_outlined,
                      size: 20,
                    ),
                  ),
                IconButton(
                  key: const Key('provider-model-catalog-toggle'),
                  tooltip: _dropdownOpen
                      ? s.text('收起候选模型', 'Collapse candidates')
                      : s.text('展开候选模型', 'Expand candidates'),
                  onPressed: _model.saving ? null : _toggleDropdown,
                  icon: Icon(
                    _dropdownOpen
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_dropdownOpen) ...[
          const SizedBox(height: 8),
          Material(
            color: nyx.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: nyx.border.withValues(alpha: 0.85),
                width: 0.8,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: _buildCandidateBody(
                theme: theme,
                colors: colors,
                nyx: nyx,
                s: s,
                query: query,
                canAddTyped: canAddTyped,
                hasCatalog: hasCatalog,
                filtered: filtered,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCandidateBody({
    required ThemeData theme,
    required ColorScheme colors,
    required NyxTheme nyx,
    required NyxStrings s,
    required String query,
    required bool canAddTyped,
    required bool hasCatalog,
    required List<String> filtered,
  }) {
    final error = _fetchedRevision == _model.endpointRevision
        ? _model.catalogError
        : null;
    if (_model.fetching) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(s.text('正在获取模型列表…', 'Fetching model list…')),
          ],
        ),
      );
    }
    if (error != null && !hasCatalog) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 18, color: colors.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ),
            TextButton(
              onPressed: () => _fetchCatalog(),
              child: Text(s.retry),
            ),
          ],
        ),
      );
    }
    if (!hasCatalog && !canAddTyped) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                s.text(
                  '可直接输入模型 ID 添加，或点右侧拉取服务商目录',
                  'Type a model ID to add, or tap right to fetch provider catalog',
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ),
            TextButton(
              onPressed: () => _fetchCatalog(),
              child: Text(s.text('获取列表', 'Fetch list')),
            ),
          ],
        ),
      );
    }

    final exactInFiltered =
        query.isNotEmpty && filtered.any((id) => id == query);
    final showManualRow = canAddTyped && !exactInFiltered;
    final itemCount = (showManualRow ? 1 : 0) + filtered.length;

    if (itemCount == 0) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          s.text(
            '没有匹配的模型，可直接手输模型 ID 后点 + 添加',
            'No matching models. Enter a model ID and tap + to add.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: itemCount,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        color: nyx.border.withValues(alpha: 0.45),
      ),
      itemBuilder: (context, index) {
        if (showManualRow && index == 0) {
          return ListTile(
            dense: true,
            leading: Icon(Icons.add_rounded, size: 18, color: nyx.accent),
            title: Text(
              s.text('添加自定义模型「$query」', 'Add custom model "$query"'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _addModel(query),
          );
        }
        final id = filtered[showManualRow ? index - 1 : index];
        final added = _model.modelIds.contains(id);
        return ListTile(
          dense: true,
          enabled: !added,
          title: Text(
            id,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: added ? nyx.muted : nyx.text,
            ),
          ),
          trailing: added
              ? Text(
                  s.text('已添加', 'Added'),
                  style: theme.textTheme.labelSmall?.copyWith(color: nyx.muted),
                )
              : Icon(Icons.add_rounded, size: 18, color: nyx.accent),
          onTap: added ? null : () => _addModel(id, clearInput: false),
        );
      },
    );
  }
}
