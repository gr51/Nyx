// 以可滚动底部面板展示视觉小说模式的历史台词。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

typedef GalgameBacklogEntry = ({String speaker, String text});

Future<void> showGalgameBacklog(
  BuildContext context,
  List<GalgameBacklogEntry> entries, {
  List<VoidCallback?> onEdit = const [],
  List<VoidCallback?> onMessageActions = const [],
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 560),
  backgroundColor: context.nyx.surface,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: FractionallySizedBox(
      heightFactor: 0.74,
      child: _GalgameBacklog(
        entries: entries,
        onEdit: onEdit,
        onMessageActions: onMessageActions,
      ),
    ),
  ),
);

class _GalgameBacklog extends StatelessWidget {
  const _GalgameBacklog({
    required this.entries,
    required this.onEdit,
    required this.onMessageActions,
  });

  final List<GalgameBacklogEntry> entries;
  final List<VoidCallback?> onEdit;
  final List<VoidCallback?> onMessageActions;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      s.text('对话履历', 'Dialogue log'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: s.text('关闭履历', 'Close log'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        s.text('暂无对话记录', 'No dialogue yet'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: entries.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 24),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final messageAction = index < onMessageActions.length
                          ? onMessageActions[index]
                          : null;
                      final editAction = index < onEdit.length
                          ? onEdit[index]
                          : null;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 6,
                        children: [
                          Text(
                            entry.speaker,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: nyx.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            entry.text,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: nyx.text,
                              fontSize: nyx.readingSize,
                              height: nyx.lineHeight,
                              fontFamily: nyx.readingFontFamily,
                            ),
                          ),
                          if (messageAction != null || editAction != null)
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                if (messageAction != null)
                                  TextButton.icon(
                                    onPressed: () {
                                      Navigator.pop(context);
                                      messageAction();
                                    },
                                    icon: const Icon(
                                      Icons.more_horiz_rounded,
                                      size: 18,
                                    ),
                                    label: Text(s.text('消息操作', 'Actions')),
                                  ),
                                if (editAction != null)
                                  TextButton.icon(
                                    onPressed: () {
                                      Navigator.pop(context);
                                      editAction();
                                    },
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    label: Text(
                                      s.text('编辑消息', 'Edit message'),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
