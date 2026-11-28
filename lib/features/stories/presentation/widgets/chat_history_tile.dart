// 呈现单条本机会话头像、摘要、对齐的状态与操作图标及保存失败恢复入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';

import '../../domain/models/chat_session.dart';
import 'chat_session_save_status.dart';
import '../services/chat_readable_preview.dart';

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
    final preview = readableChatHistoryPreview(session.preview);
    final fullText = [
      session.character.name,
      session.title,
      if (preview.isNotEmpty) preview,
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
                          6,
                          actions != null ? 2 : 10,
                          12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: ExcludeSemantics(
                                child: CharacterPortrait(
                                  name: session.character.name,
                                  width: 38,
                                  height: 38,
                                  radius: 19,
                                  canOpen: false,
                                  showZoomIcon: false,
                                  image: session.character.portraitPath == null
                                      ? null
                                      : localImageProvider(
                                          session.character.portraitPath!,
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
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
                                    if (preview.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        preview,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            if (pinned)
                              SizedBox(
                                width: 24,
                                height: 34,
                                child: Center(
                                  child: Icon(
                                    Icons.push_pin_rounded,
                                    size: 17,
                                    semanticLabel: '已置顶',
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            if (selected)
                              SizedBox(
                                width: 24,
                                height: 34,
                                child: Center(
                                  child: Icon(
                                    Icons.check_circle_outline,
                                    color: colors.primary,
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
                  padding: const EdgeInsetsDirectional.only(top: 6, end: 6),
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
