// 以带有立体表面质感、圆角立绘框与标签胶囊的角色卡展示角色信息，常用操作收进更多菜单。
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
    final nyx = context.nyx;
    final path = card.portraitPath;
    final previewText = _cleanCardPreview(
      previewCharacterText(card, card.description),
    );
    final visibleTags = tags ?? card.tags;
    final small = theme.textTheme.bodySmall?.copyWith(color: nyx.muted);
    final meta = <(IconData, String)>[
      if (card.creator.trim().isNotEmpty)
        (Icons.account_circle_outlined, card.creator.trim()),
      if (card.characterVersion.trim().isNotEmpty)
        (Icons.bookmark_outline_rounded, card.characterVersion.trim()),
    ];

    return Material(
      color: nyx.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(card),
        child: Container(
          constraints: const BoxConstraints(minHeight: 96),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 4, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: nyx.border.withValues(alpha: 0.55),
              width: 0.7,
            ),
          ),
          child: Row(
            spacing: 12,
            children: [
              CharacterPortrait(
                name: card.name,
                width: 62,
                height: 74,
                radius: 12,
                showZoomIcon: false,
                image: path == null ? null : localImageProvider(path),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Text(
                      card.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 15.5,
                      ),
                    ),
                    if (previewText.isNotEmpty)
                      Text(
                        previewText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small?.copyWith(height: 1.35),
                      ),
                    if (meta.isNotEmpty || visibleTags.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final (icon, text) in meta)
                            _Meta(
                              icon: icon,
                              text: text,
                              style: small?.copyWith(fontSize: 11.5),
                              color: nyx.muted,
                            ),
                          for (final tag in visibleTags.take(3))
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: nyx.surfaceAlt,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                tag,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: nyx.muted,
                                  fontSize: 10.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '${isFavorite ? '取消收藏' : '收藏'}${card.name}',
                    isSelected: isFavorite,
                    onPressed: onFavorite,
                    icon: Icon(
                      Icons.star_outline_rounded,
                      size: 20,
                      color: nyx.muted,
                    ),
                    selectedIcon: Icon(
                      Icons.star_rounded,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  _TileMenu(
                    card: card,
                    onEditTags: onEditTags,
                    onEdit: exportEnabled ? onEdit : null,
                    onExport: onExport == null || !exportEnabled
                        ? null
                        : () => onExport!(card),
                    onRemove: onRemove,
                    exportLabel: chooseExportFormat ? '导出' : '导出为 JSON',
                    exporting: exporting,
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

class _Meta extends StatelessWidget {
  const _Meta({
    required this.icon,
    required this.text,
    required this.style,
    required this.color,
  });

  final IconData icon;
  final String text;
  final TextStyle? style;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 3,
    children: [
      Icon(icon, size: 14, color: color),
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    ],
  );
}

enum _TileAction { tags, edit, export, remove }

class _TileMenu extends StatelessWidget {
  const _TileMenu({
    required this.card,
    required this.onEditTags,
    required this.onEdit,
    required this.onExport,
    required this.onRemove,
    required this.exportLabel,
    required this.exporting,
  });

  final CharacterCard card;
  final VoidCallback? onEditTags;
  final VoidCallback? onEdit;
  final VoidCallback? onExport;
  final VoidCallback? onRemove;
  final String exportLabel;
  final bool exporting;

  @override
  Widget build(BuildContext context) => PopupMenuButton<_TileAction>(
    tooltip: exporting ? '正在导出${card.name}' : '${card.name}的更多操作',
    icon: Icon(Icons.more_vert_rounded, color: context.nyx.muted),
    enabled: !exporting,
    onSelected: (action) => switch (action) {
      _TileAction.tags => onEditTags?.call(),
      _TileAction.edit => onEdit?.call(),
      _TileAction.export => onExport?.call(),
      _TileAction.remove => onRemove?.call(),
    },
    itemBuilder: (context) => [
      PopupMenuItem(
        value: _TileAction.tags,
        enabled: onEditTags != null,
        child: const Text('标签'),
      ),
      if (onEdit != null)
        PopupMenuItem(
          value: _TileAction.edit,
          child: Text(
            card.source == TestCharacterSource.builtIn ? '创建副本' : '编辑',
          ),
        ),
      if (onExport != null)
        PopupMenuItem(value: _TileAction.export, child: Text(exportLabel)),
      if (onRemove != null)
        const PopupMenuItem(value: _TileAction.remove, child: Text('移除')),
    ],
  );
}
