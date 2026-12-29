// 以两行（标题与最近一句）呈现单条本机会话，当前会话用清晰卡片态标识，并保留状态图标、操作与保存失败恢复入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    final nyx = context.nyx;
    final title = session.displayTitle;
    final preview = readableChatHistoryPreview(
      session.preview,
      sessionId: session.id,
    );
    final s = NyxStrings.of(context);
    final groupLabel = session.group == null
        ? null
        : s.text(
            '群聊 · ${session.group!.members.length} 人',
            'Group · ${session.group!.members.length}',
          );
    final timeLabel = _formatRelativeTime(session.updatedAt, s);
    final subtitle = [
      groupLabel,
      if (preview.isNotEmpty) preview,
    ].whereType<String>().join(' · ');
    final fullText = [
      session.character.name,
      ?groupLabel,
      title,
      if (preview.isNotEmpty) preview,
    ].join('\n');
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: selected ? nyx.surface : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: selected
            ? BorderSide(
                color: nyx.accent.withValues(alpha: isDark ? 0.52 : 0.42),
                width: 1,
              )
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
                    label: [if (pinned) s.text('已置顶', 'Pinned'), fullText].join('\n'),
                    excludeSemantics: true,
                    onTap: onOpen,
                    child: InkWell(
                      key: ValueKey('open-session:${session.id}'),
                      onTap: onOpen,
                      child: Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          10,
                          8,
                          actions != null ? 2 : 10,
                          8,
                        ),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: CharacterPortrait(
                                name: session.character.name,
                                width: 42,
                                height: 42,
                                radius: 21,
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
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                color: nyx.text,
                                                fontWeight: selected
                                                    ? FontWeight.w600
                                                    : FontWeight.w500,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        timeLabel,
                                        maxLines: 1,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: nyx.muted.withValues(
                                                alpha: 0.78,
                                              ),
                                              fontSize: 11,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ),
                                  if (subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: nyx.muted),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (pinned)
                              SizedBox(
                                width: 22,
                                height: 40,
                                child: Center(
                                  child: Icon(
                                    Icons.push_pin_rounded,
                                    size: 15,
                                    semanticLabel: s.text('已置顶', 'Pinned'),
                                    color: nyx.muted,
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
              padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 10, 8),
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

String _formatRelativeTime(DateTime timestamp, NyxStrings s) {
  final now = DateTime.now();
  final local = timestamp.toLocal();
  final diff = now.difference(local);
  if (diff.inMinutes < 1) return s.text('刚刚', 'Now');
  if (diff.inHours < 1) return s.text('${diff.inMinutes}分钟前', '${diff.inMinutes}m');
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff == 0) {
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
  if (dayDiff == 1) return s.text('昨天', 'Yesterday');
  if (local.year == now.year) return '${local.month}/${local.day}';
  return '${local.year}/${local.month}/${local.day}';
}
