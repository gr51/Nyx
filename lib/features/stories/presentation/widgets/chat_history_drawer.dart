// 组装紧凑顶栏（对话标题与角色、工坊短入口）及下方可滚动的本机会话列表。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_session.dart';
import 'chat_history_state.dart';
import 'chat_history_tile.dart';

class ChatHistoryDrawer extends StatelessWidget {
  const ChatHistoryDrawer({
    super.key,
    required this.onOpenCharacters,
    required this.onOpenStudio,
    this.onImport,
    this.sessions = const [],
    this.selectedSessionId,
    this.loading = false,
    this.loadFailed = false,
    this.hasUnreadableRecords = false,
    this.onNewSession,
    this.onOpenSession,
    this.onRetrySave,
    this.onRetryLoad,
    this.sessionActions,
    this.controls,
    this.transferActions,
    this.emptyMessage = '还没有对话',
    this.isPinned,
  });

  final VoidCallback? onOpenCharacters;
  final VoidCallback onOpenStudio;
  final VoidCallback? onImport;
  final List<ChatSession> sessions;
  final String? selectedSessionId;
  final bool loading;
  final bool loadFailed;
  final bool hasUnreadableRecords;
  final VoidCallback? onNewSession;
  final ValueChanged<String>? onOpenSession;
  final ValueChanged<String>? onRetrySave;
  final VoidCallback? onRetryLoad;
  final Widget? Function(ChatSession)? sessionActions;
  final Widget? controls;
  final Widget? transferActions;
  final String emptyMessage;
  final bool Function(String)? isPinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final isDark = theme.brightness == Brightness.dark;
    final ready = !loading && !loadFailed;
    final useFixedExtent =
        nyx.smoothPriority &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.1 &&
        sessions.every((s) => !s.saveFailed);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    final characterStyle = OutlinedButton.styleFrom(
      backgroundColor: Color.lerp(
        nyx.surface,
        nyx.accent,
        isDark ? 0.14 : 0.07,
      ),
      foregroundColor: nyx.text,
      side: BorderSide(
        color: nyx.accent.withValues(alpha: isDark ? 0.34 : 0.25),
        width: 0.75,
      ),
      shape: buttonShape,
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: theme.textTheme.labelMedium?.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
    );
    final studioStyle = OutlinedButton.styleFrom(
      backgroundColor: nyx.surface,
      foregroundColor: nyx.text,
      side: BorderSide(
        color: nyx.border.withValues(alpha: 0.75),
        width: 0.75,
      ),
      shape: buttonShape,
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: theme.textTheme.labelMedium?.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
      ),
    );

    return Drawer(
      width: (MediaQuery.sizeOf(context).width * 0.86).clamp(0.0, 360.0),
      backgroundColor: nyx.bg,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wrapped =
                      MediaQuery.textScalerOf(context).scale(14) > 19 ||
                      constraints.maxWidth < 230;
                  final characters = OutlinedButton.icon(
                    style: characterStyle,
                    onPressed: ready ? onOpenCharacters : null,
                    icon: Icon(
                      Icons.people_outline_rounded,
                      size: 15,
                      color: ready
                          ? nyx.accent
                          : nyx.muted.withValues(alpha: 0.5),
                    ),
                    label: const Text(
                      '角色',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                  final studio = OutlinedButton.icon(
                    style: studioStyle,
                    onPressed: onOpenStudio,
                    icon: Icon(
                      Icons.handyman_outlined,
                      size: 15,
                      color: nyx.muted,
                    ),
                    label: const Text(
                      '工坊',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                  final heading = Semantics(
                    header: true,
                    child: Text(
                      '对话',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: nyx.text,
                      ),
                    ),
                  );
                  final actionsRow = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      characters,
                      const SizedBox(width: 6),
                      studio,
                    ],
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wrapped)
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [heading, actionsRow],
                        )
                      else
                        Row(
                          children: [
                            Expanded(child: heading),
                            const SizedBox(width: 8),
                            actionsRow,
                          ],
                        ),
                      if (transferActions case final actions?) ...[
                        const SizedBox(height: 8),
                        actions,
                      ],
                    ],
                  );
                },
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.5,
              color: nyx.border.withValues(alpha: 0.55),
            ),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('chat-history-scroll'),
                primary: false,
                slivers: [
                  if (controls != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: controls,
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: ChatHistoryState(
                      loading: loading,
                      loadFailed: loadFailed,
                      hasUnreadableRecords: hasUnreadableRecords,
                      empty: sessions.isEmpty,
                      emptyMessage: emptyMessage,
                      onRetryLoad: onRetryLoad,
                    ),
                  ),
                  if (ready)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 16),
                      sliver: useFixedExtent
                          ? SliverFixedExtentList.builder(
                              itemExtent: 72,
                              itemCount: sessions.length,
                              itemBuilder: (context, index) {
                                final session = sessions[index];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: ChatHistoryTile(
                                    key: ValueKey(
                                      'history-session:${session.id}',
                                    ),
                                    session: session,
                                    selected: session.id == selectedSessionId,
                                    onOpen: () =>
                                        onOpenSession?.call(session.id),
                                    onRetrySave: () =>
                                        onRetrySave?.call(session.id),
                                    actions: sessionActions?.call(session),
                                    pinned:
                                        isPinned?.call(session.id) ?? false,
                                  ),
                                );
                              },
                            )
                          : SliverList.separated(
                              itemCount: sessions.length,
                              itemBuilder: (context, index) {
                                final session = sessions[index];
                                return ChatHistoryTile(
                                  key: ValueKey(
                                    'history-session:${session.id}',
                                  ),
                                  session: session,
                                  selected: session.id == selectedSessionId,
                                  onOpen: () =>
                                      onOpenSession?.call(session.id),
                                  onRetrySave: () =>
                                      onRetrySave?.call(session.id),
                                  actions: sessionActions?.call(session),
                                  pinned: isPinned?.call(session.id) ?? false,
                                );
                              },
                              separatorBuilder: (context, index) =>
                                  const SizedBox(height: 4),
                            ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
