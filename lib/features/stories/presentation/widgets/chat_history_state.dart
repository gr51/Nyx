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
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: loadFailed
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (loadFailed && !loading)
            TextButton(onPressed: onRetryLoad, child: const Text('重新读取')),
        ],
      ),
    );
  }
}
