// 展示角色库中的单张角色卡、头像与简介，并转发角色选择操作。
import 'package:material_ui/material_ui.dart';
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = card.portraitPath;
    final sourceLabel = switch (card.source) {
      TestCharacterSource.builtIn => '内置',
      TestCharacterSource.imported => '已导入',
      TestCharacterSource.test => '测试',
    };
    final description = previewCharacterText(card, card.description);
    return Card(
      semanticContainer: false,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(card),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CharacterPortrait(
                name: card.name,
                width: path == null ? 46 : 68,
                height: path == null ? 46 : 102,
                radius: path == null ? 23 : 8,
                image: path == null ? null : localImageProvider(path),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(card.name, style: theme.textTheme.titleMedium),
                        Text(sourceLabel, style: theme.textTheme.labelSmall),
                        if (onExport case final export?)
                          IconButton(
                            tooltip: exporting
                                ? '正在导出${card.name}'
                                : chooseExportFormat
                                ? '导出${card.name}'
                                : '导出${card.name}为 JSON',
                            onPressed: exportEnabled
                                ? () => export(card)
                                : null,
                            icon: const Icon(Icons.file_download_outlined),
                          ),
                      ],
                    ),
                    if (description.isNotEmpty)
                      _Description(text: description, name: card.name),
                    if ((tags ?? card.tags).isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final tag in (tags ?? card.tags).take(5))
                            Text(tag, style: theme.textTheme.labelMedium),
                        ],
                      ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        IconButton(
                          tooltip: '${isFavorite ? '取消收藏' : '收藏'}${card.name}',
                          isSelected: isFavorite,
                          onPressed: onFavorite,
                          icon: const Icon(Icons.star_outline_rounded),
                          selectedIcon: Icon(
                            Icons.star_rounded,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        if (onRemove case final remove?)
                          IconButton(tooltip: '移除${card.name}', onPressed: remove,
                            icon: const Icon(Icons.delete_outline_rounded)),
                        if (onEdit case final edit?)
                          TextButton.icon(
                            onPressed: exportEnabled ? edit : null,
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: Text(card.source == TestCharacterSource.builtIn ? '创建副本' : '编辑'),
                          ),
                        TextButton.icon(
                          onPressed: onEditTags,
                          icon: const Icon(Icons.label_outline, size: 18),
                          label: const Text('标签'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Description extends StatelessWidget {
  const _Description({required this.text, required this.name});

  final String text;
  final String name;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 3,
        )..layout(maxWidth: constraints.maxWidth);
        final exceeds = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: style,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (exceeds)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(name),
                    scrollable: true,
                    content: SelectableText(text),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                child: const Text('查看简介'),
              ),
          ],
        );
      },
    );
  }
}
