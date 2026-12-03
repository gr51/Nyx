// 在导入、预设编辑和会话选择中复用兼容提示，仅显式编辑时允许切换原文顺序。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../view_models/preset_compatibility_view_model.dart';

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
  late PresetCompatibilityViewModel _model = _createModel();
  int _orderAttempt = 0;

  PresetCompatibilityViewModel _createModel() => PresetCompatibilityViewModel(
    widget.preset,
    currentCharacter: widget.currentCharacter,
    characterId: widget.characterId,
  );

  @override
  void didUpdateWidget(PresetCompatibilityNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentCharacter != widget.currentCharacter ||
        oldWidget.characterId != widget.characterId) {
      _model.dispose();
      _model = _createModel();
    } else if (oldWidget.preset != widget.preset) {
      _model.update(widget.preset);
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => _content(context),
  );

  Widget _content(BuildContext context) {
    final editable = widget.onOrderChanged != null && _model.canSelectOrder;
    final messages = _model.messages;
    if (_model.error == null &&
        messages.isEmpty &&
        !editable &&
        (!widget.showOrder || _model.orderLabel == null)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasOrder = editable || (widget.showOrder && _model.orderLabel != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (editable)
          DropdownButtonFormField<int>(
            key: ValueKey(('preset-order', _model.selectedOrder, _orderAttempt)),
            initialValue: _model.selectedOrder,
            isExpanded: true,
            borderRadius: BorderRadius.circular(14),
            dropdownColor: colors.surface,
            iconEnabledColor: colors.onSurfaceVariant,
            iconDisabledColor: colors.onSurfaceVariant.withValues(alpha: 0.38),
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurface),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            decoration: const InputDecoration(labelText: '提示词顺序'),
            selectedItemBuilder: (context) => [
              for (final owner in _model.owners)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _model.orderChoiceLabel(owner),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            items: [
              for (final (index, owner) in _model.owners.indexed)
                DropdownMenuItem(
                  value: index,
                  child: Text(
                    _model.orderChoiceLabel(owner),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (index) {
              if (index == null) return;
              _orderAttempt++;
              final draft = _model.selectOrder(
                widget.readDraft?.call() ?? widget.preset,
                index,
              );
              if (draft != null) widget.onOrderChanged!(draft);
            },
          )
        else if (widget.showOrder && _model.orderLabel != null)
          Text(
            _model.orderLabel!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (_model.error case final error?) ...[
          if (hasOrder) const SizedBox(height: 8),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
          ),
        ],
        if (messages.isNotEmpty) ...[
          if (hasOrder || _model.error != null) const SizedBox(height: 8),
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
                child: Text('查看 ${messages.length} 项兼容提示'),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _showMessages(BuildContext context, List<String> messages) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('预设兼容提示'),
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
            TextButton(onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭')),
          ],
        ),
      );
}
