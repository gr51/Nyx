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
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          liveRegion: !compact,
          child: Text(
            '保存失败',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
        TextButton(
          onPressed: session.saving ? null : onRetry,
          child: const Text('重试保存'),
        ),
      ],
    );
  }
}
