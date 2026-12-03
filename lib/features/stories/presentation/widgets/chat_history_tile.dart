// 以两行（标题与最近一句）呈现单条本机会话，当前会话用强调色高亮，并保留状态图标、操作与保存失败恢复入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';

import '../../domain/models/chat_session.dart';
import 'chat_session_save_status.dart';
import '../../data/services/chat_readable_preview.dart';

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
    final accent = context.nyx.accent;
    final title = session.displayTitle;
    final preview = readableChatHistoryPreview(session.preview);
    final groupLabel = session.group == null
        ? null
        : '群聊 · ${session.group!.members.length} 人';
    final subtitle = [groupLabel, if (preview.isNotEmpty) preview]
        .whereType<String>()
        .join(' · ');
    final fullText = [
      session.character.name,
      ?groupLabel,
      title,
      if (preview.isNotEmpty) preview,
    ].join('\n');
    return Material(
      color: selected
          ? colors.surfaceContainerHighest.withValues(alpha: 0.85)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: selected
            ? BorderSide(color: accent.withValues(alpha: 0.32), width: 1)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
                          8,
                          actions != null ? 2 : 10,
                          8,
                        ),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: CharacterPortrait(
                                name: session.character.name,
                                width: 44,
                                height: 44,
                                radius: 22,
                                canOpen: false,
                                showZoomIcon: false,
                                image: session.character.portraitPath == null
                                    ? null
                                    : localImageProvider(
                                        session.character.portraitPath!,
                                      ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: selected ? accent : null,
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  if (subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: selected
                                                ? accent.withValues(alpha: 0.82)
                                                : colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (pinned)
                              SizedBox(
                                width: 24,
                                height: 40,
                                child: Center(
                                  child: Icon(
                                    Icons.push_pin_rounded,
                                    size: 16,
                                    semanticLabel: '已置顶',
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            if (selected)
                              SizedBox(
                                width: 24,
                                height: 40,
                                child: Center(
                                  child: Icon(
                                    Icons.check_circle_outline,
                                    color: accent,
                                    semanticLabel: '当前对话',
                                    size: 18,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (actions != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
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
