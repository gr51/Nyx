// 在导入、预设编辑和会话选择中展示原生顺序组与兼容提示。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../view_models/preset_compatibility_view_model.dart';
import 'preset_compatibility_scope.dart';

class PresetCompatibilityNotice extends StatefulWidget {
  const PresetCompatibilityNotice({
    super.key,
    required this.preset,
    this.currentCharacter = false,
    this.characterId,
    this.showOrder = false,
    this.onOrderChanged,
    this.readDraft,
  });

  final Preset preset;
  final bool currentCharacter;
  final String? characterId;
  final bool showOrder;

  /// Returns a detached draft. The existing editor owns saving and its scope.
  final ValueChanged<Preset>? onOrderChanged;
  final Preset Function()? readDraft;

  @override
  State<PresetCompatibilityNotice> createState() =>
      _PresetCompatibilityNoticeState();
}

class _PresetCompatibilityNoticeState extends State<PresetCompatibilityNotice> {
  PresetCompatibilityViewModel? _model;
  int _orderAttempt = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateModel();
  }

  void _updateModel() {
    if (widget.preset.sourceArchive == null &&
        widget.preset.promptOrders.isEmpty) {
      _model?.dispose();
      _model = null;
      return;
    }
    final compatibility = PresetCompatibilityScope.of(context);
    final model = _model;
    if (model == null ||
        !identical(model.compatibility, compatibility) ||
        model.currentCharacter != widget.currentCharacter ||
        model.characterId != widget.characterId) {
      model?.dispose();
      _model = PresetCompatibilityViewModel(
        widget.preset,
        compatibility: compatibility,
        currentCharacter: widget.currentCharacter,
        characterId: widget.characterId,
      );
    } else {
      model.update(widget.preset);
    }
  }

  @override
  void didUpdateWidget(PresetCompatibilityNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentCharacter != widget.currentCharacter ||
        oldWidget.characterId != widget.characterId ||
        oldWidget.preset != widget.preset) {
      _updateModel();
    }
  }

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    if (model == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => _content(context, model),
    );
  }

  Widget _content(BuildContext context, PresetCompatibilityViewModel model) {
    final editable = widget.onOrderChanged != null && model.canSelectOrder;
    final messages = model.messages;
    if (model.error == null &&
        messages.isEmpty &&
        !editable &&
        (!widget.showOrder || model.orderLabel == null)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);
    final hasOrder = editable || (widget.showOrder && model.orderLabel != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (editable)
          NyxSelectField<int>(
            key: ValueKey(('preset-order', model.selectedOrder, _orderAttempt)),
            label: s.text('提示词顺序', 'Prompt Order'),
            value: model.selectedOrder,
            options: [
              for (final (index, owner) in model.owners.indexed)
                NyxSelectOption<int>(
                  value: index,
                  label: model.orderChoiceLabel(owner),
                ),
            ],
            onChanged: (index) {
              _orderAttempt++;
              final draft = model.selectOrder(
                widget.readDraft?.call() ?? widget.preset,
                index,
              );
              if (draft != null) widget.onOrderChanged!(draft);
            },
          )
        else if (widget.showOrder && model.orderLabel != null)
          Text(
            model.orderLabel!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (model.error case final error?) ...[
          if (hasOrder) const SizedBox(height: 8),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
          ),
        ],
        if (messages.isNotEmpty) ...[
          if (hasOrder || model.error != null) const SizedBox(height: 8),
          Text(
            messages.first,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (messages.length > 1)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _showMessages(context, messages),
                child: Text(
                  s.text('查看 ${messages.length} 项兼容提示', 'View ${messages.length} compatibility notes'),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _showMessages(BuildContext context, List<String> messages) =>
      showDialog<void>(
        context: context,
        builder: (context) {
          final s = NyxStrings.of(context);
          return AlertDialog(
            title: Text(s.text('预设兼容提示', 'Preset Compatibility Notes')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, message) in messages.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
                      child: Text(message),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.close),
              ),
            ],
          );
        },
      );
}
