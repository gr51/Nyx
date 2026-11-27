// 组装可滚动的本机会话列表、新建入口与角色、工坊和导入导航。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_session.dart';
import 'chat_history_state.dart';
import 'chat_history_tile.dart';

class ChatHistoryDrawer extends StatelessWidget {
  const ChatHistoryDrawer({
    super.key,
    required this.onOpenCharacters,
    required this.onOpenStudio,
    required this.onImport,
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
  final VoidCallback onImport;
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
    final colors = theme.colorScheme;
    final ready = !loading && !loadFailed;
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('对话', style: theme.textTheme.titleLarge),
                  if (onNewSession != null) ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: ready ? onNewSession : null,
                      icon: const Icon(Icons.add),
                      label: const Text('新建对话'),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('chat-history-scroll'),
                primary: false,
                slivers: [
                  if (controls != null) SliverToBoxAdapter(child: Padding(
                    padding: const EdgeInsets.all(12), child: controls)),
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
                      padding: const EdgeInsets.all(12),
                      sliver: SliverList.separated(
                        itemCount: sessions.length,
                        itemBuilder: (context, index) {
                          final session = sessions[index];
                          return ChatHistoryTile(
                            key: ValueKey('history-session:${session.id}'),
                            session: session,
                            selected: session.id == selectedSessionId,
                            onOpen: () => onOpenSession?.call(session.id),
                            onRetrySave: () => onRetrySave?.call(session.id),
                            actions: sessionActions?.call(session),
                            pinned: isPinned?.call(session.id) ?? false,
                          );
                        },
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 8),
                      ),
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final vertical =
                          MediaQuery.textScalerOf(context).scale(14) > 20 ||
                          constraints.maxWidth < 250;
                      final buttonShape = RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      );
                      final characters = OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          shape: buttonShape,
                          minimumSize: const Size.fromHeight(40),
                        ),
                        onPressed: ready ? onOpenCharacters : null,
                        icon: const Icon(Icons.people_outline, size: 18),
                        label: const Text('角色', textAlign: TextAlign.center),
                      );
                      final studio = OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          shape: buttonShape,
                          minimumSize: const Size.fromHeight(40),
                        ),
                        onPressed: onOpenStudio,
                        icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                        label: const Text('工坊', textAlign: TextAlign.center),
                      );
                      final smartImport = Tooltip(
                        message: '智能导入',
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            shape: buttonShape,
                            minimumSize: const Size.fromHeight(40),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: onImport,
                          icon:
                              const Icon(Icons.file_upload_outlined, size: 18),
                          label: const Text(
                            '智能导入',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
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
                      final secondaryRow = transferActions == null
                          ? smartImport
                          : vertical
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    transferActions!,
                                    const SizedBox(height: 8),
                                    smartImport,
                                  ],
                                )
                              : Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: transferActions!),
                                    const SizedBox(width: 8),
                                    Expanded(child: smartImport),
                                  ],
                                );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          primaryRow,
                          const SizedBox(height: 8),
                          secondaryRow,
                        ],
                      );
                    },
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
