// 呈现词条按身份多选范围及批量操作，删除前明确包括隐藏的已选词条。
import 'package:material_ui/material_ui.dart';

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
                  '已选 $count 个词条${hiddenCount == 0 ? '' : '（其中 $hiddenCount 个不在当前结果中）'}',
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
                    child: const Text('选择当前结果'),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onClear,
                    child: const Text('清除选择'),
                  ),
                  TextButton(onPressed: onDone, child: const Text('结束多选')),
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: count == 0 ? null : onEnable,
                    child: const Text('启用所选'),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onDisable,
                    child: const Text('停用所选'),
                  ),
                  TextButton(
                    onPressed: count == 0 ? null : onDelete,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.error,
                    ),
                    child: const Text('删除所选'),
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
          final maxListHeight = (MediaQuery.sizeOf(context).height * 0.36)
              .clamp(120.0, 280.0);
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            title: Text('删除所选的 ${entries.length} 个词条？'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hidden > 0) ...[
                    Text('包含 $hidden 个当前搜索结果外的词条。'),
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
                            worldbookEntryTitle(entries[index]),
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
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          );
        },
      ) ??
      false;
}
