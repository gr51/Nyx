// 在批量选中消息模式下展示底部精简操作条，支持隐藏、恢复、删除与取消。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class ChatBatchActionBar extends StatelessWidget {
  const ChatBatchActionBar({
    super.key,
    required this.selectedCount,
    required this.onHide,
    this.onFold,
    required this.onRestore,
    required this.onDelete,
    required this.onCancel,
    this.busy = false,
  });

  final int selectedCount;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onRestore;
  final VoidCallback? onDelete;
  final VoidCallback onCancel;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final enabled = !busy && selectedCount > 0;
    final isDark = nyx.brightness == Brightness.dark;
    final neutralStyle = OutlinedButton.styleFrom(
      backgroundColor: nyx.surfaceAlt.withValues(alpha: isDark ? 0.72 : 0.75),
      foregroundColor: nyx.text,
      side: BorderSide(color: nyx.border.withValues(alpha: 0.8), width: 0.75),
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      textStyle: theme.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w500,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        border: Border(
          top: BorderSide(color: nyx.border.withValues(alpha: 0.75), width: 0.6),
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.checklist_rounded,
                    size: 18,
                    color: nyx.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      NyxStrings.tr(
                        context,
                        '已选中 $selectedCount 条消息',
                        '$selectedCount selected',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: nyx.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('chat-batch-cancel'),
                    onPressed: busy ? null : onCancel,
                    style: TextButton.styleFrom(
                      foregroundColor: nyx.muted,
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(NyxStrings.of(context).cancel),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('chat-batch-hide'),
                      onPressed: enabled ? onHide : null,
                      style: neutralStyle,
                      icon: const Icon(Icons.visibility_off_outlined, size: 17),
                      label: Text(
                        NyxStrings.tr(context, '隐藏', 'Hide'),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('chat-batch-restore'),
                      onPressed: enabled ? onRestore : null,
                      style: neutralStyle,
                      icon: const Icon(Icons.visibility_outlined, size: 17),
                      label: Text(
                        NyxStrings.tr(context, '恢复显示', 'Show'),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('chat-batch-delete'),
                      onPressed: enabled ? onDelete : null,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: colors.error.withValues(
                          alpha: isDark ? 0.14 : 0.08,
                        ),
                        foregroundColor: colors.error,
                        side: BorderSide(
                          color: colors.error.withValues(alpha: 0.32),
                          width: 0.75,
                        ),
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                        textStyle: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: Text(NyxStrings.of(context).delete),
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
}
