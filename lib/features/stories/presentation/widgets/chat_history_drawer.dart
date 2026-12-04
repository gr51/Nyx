// 组装顶部角色与工坊导航及下方可滚动的本机会话列表。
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
      borderRadius: BorderRadius.circular(12),
    );
    final characterStyle = OutlinedButton.styleFrom(
      backgroundColor: Color.lerp(
        nyx.surface,
        nyx.accent,
        isDark ? 0.14 : 0.08,
      ),
      foregroundColor: nyx.text,
      side: BorderSide(
        color: nyx.accent.withValues(alpha: isDark ? 0.34 : 0.28),
        width: 0.8,
      ),
      shape: buttonShape,
      minimumSize: const Size.fromHeight(44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    );
    final studioStyle = OutlinedButton.styleFrom(
      backgroundColor: nyx.surface,
      foregroundColor: nyx.text,
      side: BorderSide(
        color: nyx.border.withValues(alpha: 0.72),
        width: 0.75,
      ),
      shape: buttonShape,
      minimumSize: const Size.fromHeight(44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      textStyle: theme.textTheme.labelLarge?.copyWith(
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
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final vertical =
                      MediaQuery.textScalerOf(context).scale(14) > 20 ||
                      constraints.maxWidth < 240;
                  final characters = OutlinedButton.icon(
                    style: characterStyle,
                    onPressed: ready ? onOpenCharacters : null,
                    icon: Icon(
                      Icons.people_outline_rounded,
                      size: 18,
                      color: ready
                          ? nyx.accent
                          : nyx.muted.withValues(alpha: 0.5),
                    ),
                    label: const Text(
                      '角色',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  );
                  final studio = OutlinedButton.icon(
                    style: studioStyle,
                    onPressed: onOpenStudio,
                    icon: Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: nyx.muted,
                    ),
                    label: const Text(
                      '工坊',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  );
                  final primaryRow = vertical
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            characters,
                            const SizedBox(height: 8),
                            studio,
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: characters),
                            const SizedBox(width: 8),
                            Expanded(child: studio),
                          ],
                        );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      primaryRow,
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
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 14, 2),
              child: Semantics(
                header: true,
                child: Text(
                  '对话',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: nyx.muted,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('chat-history-scroll'),
                primary: false,
                slivers: [
                  if (controls != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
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
