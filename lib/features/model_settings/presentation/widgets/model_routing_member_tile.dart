// 展示路由成员与手动选用状态，将按钮排序收进菜单并保留拖动替代。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';

class ModelRoutingMemberTile extends StatelessWidget {
  const ModelRoutingMemberTile({
    super.key,
    required this.modelId,
    required this.providerName,
    required this.index,
    required this.manual,
    required this.selected,
    required this.saving,
    required this.onPick,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
    required this.tileKey,
  });

  final String modelId;
  final String providerName;
  final int index;
  final bool manual;
  final bool selected;
  final bool saving;
  final VoidCallback? onPick;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;
  final Key tileKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = context.nyx;
    final s = NyxStrings.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        key: tileKey,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
        title: Text(modelId, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: providerName.isEmpty
            ? null
            : Text(providerName, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: manual
            ? Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? colors.primary : colors.onSurfaceVariant,
                semanticLabel: selected
                    ? s.text('手动使用', 'Selected')
                    : s.text('未选用', 'Not selected'),
              )
            : Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tokens.surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: tokens.border),
                ),
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
        selected: manual && selected,
        onTap: saving ? null : onPick,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!saving)
              ReorderableDragStartListener(
                index: index,
                child: Tooltip(
                  message: s.text('拖动排序', 'Drag to reorder'),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(
                      Icons.drag_handle_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            if (onMoveUp == null && onMoveDown == null)
              IconButton(
                tooltip: s.text('移除成员', 'Remove member'),
                icon: Icon(Icons.delete_outline_rounded, color: colors.error),
                onPressed: saving ? null : onRemove,
              )
            else
              IconButton(
                tooltip: s.text('成员操作', 'Member actions'),
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: saving
                    ? null
                    : () async {
                        final action = await showNyxActionSheet<String>(
                          context: context,
                          title: modelId,
                          subtitle: providerName.isEmpty ? null : providerName,
                          actions: [
                            NyxSheetAction(
                              value: 'up',
                              label: s.text('上移', 'Move up'),
                              icon: Icons.arrow_upward_rounded,
                              enabled: onMoveUp != null,
                            ),
                            NyxSheetAction(
                              value: 'down',
                              label: s.text('下移', 'Move down'),
                              icon: Icons.arrow_downward_rounded,
                              enabled: onMoveDown != null,
                            ),
                            NyxSheetAction(
                              value: 'remove',
                              label: s.text('移除成员', 'Remove member'),
                              icon: Icons.delete_outline_rounded,
                              destructive: true,
                            ),
                          ],
                        );
                        if (action == null || !context.mounted) return;
                        switch (action) {
                          case 'up':
                            onMoveUp?.call();
                          case 'down':
                            onMoveDown?.call();
                          case 'remove':
                            onRemove();
                        }
                      },
              ),
          ],
        ),
      ),
    );
  }
}
