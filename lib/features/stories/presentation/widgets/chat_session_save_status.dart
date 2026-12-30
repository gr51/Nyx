// 仅在会话保存失败时显示简短恢复入口，正常自动保存不显示提示。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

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
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final isDark = nyx.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(compact ? 10 : 14),
        border: Border.all(
          color: colors.error.withValues(alpha: isDark ? 0.32 : 0.24),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          compact ? 8 : 12,
          compact ? 4 : 7,
          compact ? 6 : 8,
          compact ? 4 : 7,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: compact ? 18 : 22,
              height: compact ? 18 : 22,
              decoration: BoxDecoration(
                color: colors.error.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(compact ? 5 : 7),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.error_outline_rounded,
                size: compact ? 12.5 : 14,
                color: colors.error,
              ),
            ),
            SizedBox(width: compact ? 6 : 8),
            Semantics(
              liveRegion: !compact,
              child: Text(
                NyxStrings.tr(context, '保存失败', 'Save failed'),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.text),
              ),
            ),
            SizedBox(width: compact ? 6 : 8),
            TextButton(
              onPressed: session.saving ? null : onRetry,
              style: nyxBannerActionStyle(context).copyWith(
                minimumSize: WidgetStatePropertyAll(Size(0, compact ? 26 : 30)),
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: compact ? 9 : 11),
                ),
              ),
              child: Text(NyxStrings.tr(context, '重试保存', 'Retry save')),
            ),
          ],
        ),
      ),
    );
  }
}
