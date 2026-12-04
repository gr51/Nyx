// 呈现本机会话读取、失败、损坏记录提示与空列表状态。
import 'package:material_ui/material_ui.dart';

class ChatHistoryState extends StatelessWidget {
  const ChatHistoryState({
    super.key,
    this.loading = false,
    this.loadFailed = false,
    this.hasUnreadableRecords = false,
    this.empty = false,
    this.emptyMessage = '还没有对话',
    this.onRetryLoad,
  });

  final bool loading;
  final bool loadFailed;
  final bool hasUnreadableRecords;
  final bool empty;
  final String emptyMessage;
  final VoidCallback? onRetryLoad;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = loading
        ? '正在读取本机对话…'
        : loadFailed
        ? '无法读取本机对话。请重试，原有记录不会被覆盖。'
        : hasUnreadableRecords
        ? '部分对话无法读取，原文件已保留。仍可打开其他对话。'
        : empty
        ? emptyMessage
        : null;
    if (message == null) return const SizedBox.shrink();
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: loadFailed
              ? theme.colorScheme.errorContainer.withValues(
                  alpha: isDark ? 0.22 : 0.38,
                )
              : theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: isDark ? 0.45 : 0.65,
                ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: (loadFailed
                    ? theme.colorScheme.error
                    : theme.colorScheme.outlineVariant)
                .withValues(alpha: 0.28),
            width: 0.75,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      loading
                          ? Icons.hourglass_top_rounded
                          : loadFailed
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: loadFailed
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (loadFailed && !loading) ...[
                const SizedBox(height: 6),
                TextButton(
                  onPressed: onRetryLoad,
                  style: TextButton.styleFrom(
                    backgroundColor: theme.colorScheme.secondaryContainer
                        .withValues(alpha: isDark ? 0.55 : 0.75),
                    foregroundColor: theme.colorScheme.onSecondaryContainer,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    textStyle: theme.textTheme.labelMedium,
                  ),
                  child: const Text('重新读取'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
