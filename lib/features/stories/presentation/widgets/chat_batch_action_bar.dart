// 在批量选中消息模式下展示底部精简操作条，支持隐藏、折叠、恢复、删除与取消。
import 'package:material_ui/material_ui.dart';

class ChatBatchActionBar extends StatelessWidget {
  const ChatBatchActionBar({
    super.key,
    required this.selectedCount,
    required this.onHide,
    required this.onFold,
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
    final enabled = !busy && selectedCount > 0;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: 4,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.checklist_rounded,
                    size: 18,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '已选中 $selectedCount 条消息',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  TextButton(
                    key: const Key('chat-batch-cancel'),
                    onPressed: busy ? null : onCancel,
                    child: const Text('取消'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const Key('chat-batch-hide'),
                      onPressed: enabled ? onHide : null,
                      icon: const Icon(Icons.visibility_off_outlined, size: 17),
                      label: const Text('隐藏'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('chat-batch-fold'),
                      onPressed: enabled ? onFold : null,
                      icon: const Icon(Icons.unfold_less_rounded, size: 17),
                      label: const Text('折叠'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('chat-batch-restore'),
                      onPressed: enabled ? onRestore : null,
                      icon: const Icon(Icons.visibility_outlined, size: 17),
                      label: const Text('恢复显示'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('chat-batch-delete'),
                      onPressed: enabled ? onDelete : null,
                      style: FilledButton.styleFrom(
                        foregroundColor: colors.error,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text('删除'),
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
