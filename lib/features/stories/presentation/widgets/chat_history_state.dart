// 呈现本机会话读取、失败、损坏记录提示与空列表状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

class ChatHistoryState extends StatelessWidget {
  const ChatHistoryState({
    super.key,
    this.loading = false,
    this.loadFailed = false,
    this.hasUnreadableRecords = false,
    this.empty = false,
    this.emptyMessage,
    this.onRetryLoad,
  });

  final bool loading;
  final bool loadFailed;
  final bool hasUnreadableRecords;
  final bool empty;
  final String? emptyMessage;
  final VoidCallback? onRetryLoad;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    if (loading) {
      return Semantics(
        label: s.text('正在读取本机对话', 'Loading local conversations'),
        child: const NyxListSkeleton(
          itemCount: 4,
          showLeadingAvatar: true,
          padding: EdgeInsets.fromLTRB(14, 10, 14, 12),
        ),
      );
    }
    final message = loadFailed
        ? s.text(
            '无法读取本机对话。请重试，原有记录不会被覆盖。',
            'Could not load local conversations. Please retry; existing records are preserved.',
          )
        : hasUnreadableRecords
        ? s.text(
            '部分对话无法读取，原文件已保留。仍可打开其他对话。',
            'Some conversations could not be read. Original files were preserved; other chats remain accessible.',
          )
        : null;
    if (message == null) {
      if (!empty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
        child: Semantics(
          liveRegion: true,
          child: Text(
            emptyMessage ?? s.text('还没有对话', 'No conversations yet'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: NyxStatusBanner(
        message: message,
        tone: loadFailed ? NyxStatusTone.error : NyxStatusTone.info,
        icon: loadFailed
            ? Icons.error_outline_rounded
            : Icons.info_outline_rounded,
        actions: [
          if (loadFailed)
            TextButton(
              onPressed: onRetryLoad,
              style: nyxBannerActionStyle(context),
              child: Text(s.text('重新读取', 'Reload')),
            ),
        ],
      ),
    );
  }
}
