// 以可滚动底部面板展示视觉小说模式的历史台词。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
  builder: (context) => FractionallySizedBox(
    heightFactor: 0.74,
    child: _GalgameBacklog(
      entries: entries,
      onEdit: onEdit,
      onMessageActions: onMessageActions,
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
                    child: Text('对话履历', style: theme.textTheme.titleMedium),
                  ),
                ),
                IconButton(
                  tooltip: '关闭履历',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: entries.length,
              separatorBuilder: (context, index) => const Divider(height: 24),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      entry.speaker,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.muted,
                      ),
                    ),
                    Text(
                      entry.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: nyx.readingSize,
                        height: nyx.lineHeight,
                        fontFamily: nyx.readingFontFamily,
                      ),
                    ),
                    if (index < onMessageActions.length &&
                        onMessageActions[index] != null)
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(context);
                          onMessageActions[index]!();
                        },
                        icon: const Icon(Icons.more_horiz_rounded),
                        label: const Text('消息操作'),
                      ),
                    if (index < onEdit.length && onEdit[index] != null)
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(context);
                          onEdit[index]!();
                        },
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('编辑消息'),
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
