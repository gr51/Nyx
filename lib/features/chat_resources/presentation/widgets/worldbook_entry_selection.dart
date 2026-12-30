// 呈现词条按身份多选范围及批量操作，删除前明确包括隐藏的已选词条。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/worldbook_entry.dart';
import 'worldbook_labels.dart';

class WorldbookEntrySelection extends StatelessWidget {
  const WorldbookEntrySelection({
    super.key,
    required this.count,
    required this.hiddenCount,
    required this.onSelectShown,
    required this.onClear,
    required this.onEnable,
    required this.onDisable,
    required this.onDelete,
    required this.onDone,
  });
  final int count;
  final int hiddenCount;
  final VoidCallback onSelectShown,
      onClear,
      onEnable,
      onDisable,
      onDelete,
      onDone;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Card(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  hiddenCount == 0
                      ? s.text('已选 $count 个词条', '$count selected')
                      : s.text(
                          '已选 $count 个词条（其中 $hiddenCount 个不在当前结果中）',
                          '$count selected ($hiddenCount outside current results)',
                        ),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: onSelectShown,
                    child: Text(s.text('选择当前结果', 'Select Shown')),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onClear,
                    child: Text(s.text('清除选择', 'Clear Selection')),
                  ),
                  TextButton(
                    onPressed: onDone,
                    child: Text(s.text('结束多选', 'Done')),
                  ),
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: count == 0 ? null : onEnable,
                    child: Text(s.text('启用所选', 'Enable Selected')),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onDisable,
                    child: Text(s.text('停用所选', 'Disable Selected')),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onDelete,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.error,
                    ),
                    child: Text(s.text('删除所选', 'Delete Selected')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmWorldbookEntryDeletion(
  BuildContext context, {
  required List<WorldbookEntry> entries,
  required Set<String> shownIds,
}) async {
  final hidden = entries.where((entry) => !shownIds.contains(entry.id)).length;
  return await showDialog<bool>(
        context: context,
        builder: (context) {
          final s = NyxStrings.of(context);
          final maxListHeight = (MediaQuery.sizeOf(context).height * 0.36)
              .clamp(120.0, 280.0);
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            title: Text(
              s.text('删除所选的 ${entries.length} 个词条？', 'Delete ${entries.length} selected entries?'),
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hidden > 0) ...[
                    Text(
                      s.text(
                        '包含 $hidden 个当前搜索结果外的词条。',
                        'Includes $hidden entries outside current search results.',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxListHeight),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: entries.length,
                        itemBuilder: (context, index) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            worldbookEntryTitle(entries[index], s),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.delete),
              ),
            ],
          );
        },
      ) ??
      false;
}
