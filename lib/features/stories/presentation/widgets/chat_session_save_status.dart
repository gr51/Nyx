// 仅在会话保存失败时显示简短恢复入口，正常自动保存不显示提示。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_session.dart';

class ChatSessionSaveStatus extends StatelessWidget {
  const ChatSessionSaveStatus({
    super.key,
    required this.session,
    required this.onRetry,
    this.compact = false,
  });

  final ChatSession session;
  final VoidCallback onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!session.saveFailed) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.22 : 0.38,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.26),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 15,
              color: theme.colorScheme.error,
            ),
            const SizedBox(width: 6),
            Semantics(
              liveRegion: !compact,
              child: Text(
                '保存失败',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: session.saving ? null : onRetry,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('重试保存'),
            ),
          ],
        ),
      ),
    );
  }
}
