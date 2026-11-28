// 以主次分明的紧凑卡片展示角色头像、摘要、标签与常用操作，并保留原图与完整简介查看入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/platform/local_image_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/services/character_macros.dart';
import 'character_portrait.dart';

class LibraryCharacterTile extends StatelessWidget {
  const LibraryCharacterTile({
    super.key,
    required this.card,
    required this.onSelect,
    this.isFavorite = false,
    this.tags,
    this.onFavorite,
    this.onEditTags,
    this.onExport,
    this.onEdit,
    this.onRemove,
    this.chooseExportFormat = false,
    this.exportEnabled = true,
    this.exporting = false,
  });

  final CharacterCard card;
  final ValueChanged<CharacterCard> onSelect;
  final bool isFavorite;
  final List<String>? tags;
  final VoidCallback? onFavorite;
  final VoidCallback? onEditTags;
  final ValueChanged<CharacterCard>? onExport;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;
  final bool chooseExportFormat;
  final bool exportEnabled;
  final bool exporting;

  void _showDetails(BuildContext context, String description) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(card.name),
        scrollable: true,
        content: SelectableText(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  static String _cleanCardPreview(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'<[^>]{1,64}>'), ' ')
        .replaceAll(RegExp(r'\[[^\[\]]{1,48}\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? raw.trim() : cleaned;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final path = card.portraitPath;
    final sourceLabel = switch (card.source) {
      TestCharacterSource.builtIn => '内置',
      TestCharacterSource.imported => '已导入',
      TestCharacterSource.test => '测试',
    };
    final description = previewCharacterText(card, card.description);
    final previewText = _cleanCardPreview(description);
    final visibleTags = (tags ?? card.tags).take(3).toList();

    return Card(
      semanticContainer: false,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: nyx.border, width: 0.9),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(card),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CharacterPortrait(
                    name: card.name,
                    width: 62,
                    height: 62,
                    radius: 14,
                    showZoomIcon: false,
                    image: path == null ? null : localImageProvider(path),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    card.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerHigh,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      sourceLabel,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: nyx.muted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip:
                                  '${isFavorite ? '取消收藏' : '收藏'}${card.name}',
                              isSelected: isFavorite,
                              onPressed: onFavorite,
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Icons.star_outline_rounded,
                                size: 20,
                                color: nyx.muted,
                              ),
                              selectedIcon: Icon(
                                Icons.star_rounded,
                                size: 20,
                                color: colors.primary,
                              ),
                            ),
                          ],
                        ),
                        if (previewText.isNotEmpty)
                          Text(
                            previewText,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: nyx.muted,
                              height: 1.45,
                            ),
                          ),
                        if (visibleTags.isNotEmpty)
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in visibleTags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: nyx.border.withValues(alpha: 0.7),
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    tag,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: nyx.muted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow.withValues(alpha: 0.45),
                border: Border(
                  top: BorderSide(
                    color: nyx.border.withValues(alpha: 0.65),
                    width: 0.8,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 2,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (description.isNotEmpty)
                            TextButton(
                              onPressed: () =>
                                  _showDetails(context, description),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('简介'),
                            ),
                          if (onEdit case final edit?)
                            TextButton.icon(
                              onPressed: exportEnabled ? edit : null,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.edit_outlined, size: 15),
                              label: Text(
                                card.source == TestCharacterSource.builtIn
                                    ? '创建副本'
                                    : '编辑',
                              ),
                            ),
                          TextButton.icon(
                            onPressed: onEditTags,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.label_outline, size: 15),
                            label: const Text('标签'),
                          ),
                        ],
                      ),
                    ),
                    if (onExport case final export?)
                      IconButton(
                        tooltip: exporting
                            ? '正在导出${card.name}'
                            : chooseExportFormat
                            ? '导出${card.name}'
                            : '导出${card.name}为 JSON',
                        onPressed: exportEnabled ? () => export(card) : null,
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.file_download_outlined,
                          size: 18,
                          color: nyx.muted,
                        ),
                      ),
                    if (onRemove case final remove?)
                      IconButton(
                        tooltip: '移除${card.name}',
                        onPressed: remove,
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: nyx.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
