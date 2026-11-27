// 呈现单条本机会话摘要、当前选中状态与独立保存失败恢复入口。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_session.dart';
import 'chat_session_save_status.dart';

class ChatHistoryTile extends StatelessWidget {
  const ChatHistoryTile({
    super.key,
    required this.session,
    required this.selected,
    required this.onOpen,
    required this.onRetrySave,
    this.actions,
    this.pinned = false,
  });

  final ChatSession session;
  final bool selected;
  final VoidCallback onOpen;
  final VoidCallback onRetrySave;
  final Widget? actions;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fullText = [
      session.character.name,
      session.title,
      if (session.preview.isNotEmpty) session.preview,
    ].join('\n');
    return Material(
      color: selected ? colors.secondaryContainer : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? colors.primary : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Tooltip(
                  message: fullText,
                  excludeFromSemantics: true,
                  child: Semantics(
                    container: true,
                    selected: selected,
                    button: true,
                    label: [if (pinned) '已置顶', fullText].join('\n'),
                    excludeSemantics: true,
                    onTap: onOpen,
                    child: InkWell(
                      key: ValueKey('open-session:${session.id}'),
                      onTap: onOpen,
                      child: Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          12,
                          12,
                          actions != null ? 4 : 12,
                          12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ExcludeSemantics(
                              child: Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: selected
                                      ? colors.primary.withValues(alpha: 0.14)
                                      : colors.surfaceContainerHigh,
                                  border: Border.all(
                                    color: selected
                                        ? colors.primary.withValues(alpha: 0.35)
                                        : colors.outlineVariant,
                                    width: 0.9,
                                  ),
                                ),
                                child: Text(
                                  session.character.name.trim().characters.firstOrNull ??
                                      '?',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: selected
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    session.character.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    session.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  if (session.preview.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      session.preview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (pinned) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.push_pin,
                                size: 17,
                                semanticLabel: '已置顶',
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                            if (selected) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.check_circle_outline,
                                color: colors.primary,
                                semanticLabel: '当前对话',
                                size: 19,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (actions != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 6, end: 4),
                  child: actions!,
                ),
            ],
          ),
          if (session.saveFailed)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
              child: ChatSessionSaveStatus(
                session: session,
                compact: true,
                onRetry: onRetrySave,
              ),
            ),
        ],
      ),
    );
  }
}
