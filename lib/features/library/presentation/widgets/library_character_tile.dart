// 以带有立体表面质感、圆角立绘框与标签胶囊的角色卡展示角色信息，常用操作收进更多菜单。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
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

    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: nyx.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(card),
        child: Container(
          constraints: const BoxConstraints(minHeight: 102),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 6, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: nyx.border.withValues(alpha: isDark ? 0.75 : 0.85),
              width: 0.75,
            ),
          ),
          child: Row(
            spacing: 13,
            children: [
              CharacterPortrait(
                name: card.name,
                width: 64,
                height: 80,
                radius: 8,
                showZoomIcon: false,
                image: path == null ? null : localImageProvider(path),
              ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Text(
                        card.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          letterSpacing: -0.1,
                        ),
                      ),
                      if (previewText.isNotEmpty)
                        Text(
                          previewText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: small?.copyWith(height: 1.38, fontSize: 12.5),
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
                                  color: nyx.surfaceAlt.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: nyx.border.withValues(alpha: 0.45),
                                    width: 0.5,
                                  ),
                                ),
                                child: Text(
                                  tag,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: nyx.muted,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w500,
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
                      tooltip: isFavorite
                          ? NyxStrings.tr(
                              context,
                              '取消收藏${card.name}',
                              'Unfavorite ${card.name}',
                            )
                          : NyxStrings.tr(
                              context,
                              '收藏${card.name}',
                              'Favorite ${card.name}',
                            ),
                      isSelected: isFavorite,
                      visualDensity: VisualDensity.compact,
                      onPressed: onFavorite == null
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              onFavorite!();
                            },
                      icon: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutBack,
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.72,
                                end: 1.0,
                              ).animate(animation),
                              child: child,
                            ),
                        child: Icon(
                          isFavorite
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          key: ValueKey(isFavorite),
                          size: 19,
                          color: isFavorite
                              ? theme.colorScheme.primary
                              : nyx.muted.withValues(alpha: 0.85),
                        ),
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
                      exportLabel: chooseExportFormat
                          ? NyxStrings.tr(context, '导出', 'Export')
                          : NyxStrings.tr(context, '导出为 JSON', 'Export as JSON'),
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final actions = <NyxSheetAction<_TileAction>>[
      if (onEditTags != null)
        NyxSheetAction(
          value: _TileAction.tags,
          label: s.text('标签', 'Tags'),
          icon: Icons.label_outline_rounded,
        ),
      if (onEdit != null)
        NyxSheetAction(
          value: _TileAction.edit,
          label: card.source == TestCharacterSource.builtIn
              ? s.text('创建副本', 'Duplicate')
              : s.text('编辑', 'Edit'),
          icon: card.source == TestCharacterSource.builtIn
              ? Icons.copy_outlined
              : Icons.edit_outlined,
        ),
      if (onExport != null)
        NyxSheetAction(
          value: _TileAction.export,
          label: exportLabel,
          icon: Icons.file_upload_outlined,
        ),
      if (onRemove != null)
        NyxSheetAction(
          value: _TileAction.remove,
          label: s.text('移除', 'Remove'),
          icon: Icons.delete_outline_rounded,
          destructive: true,
        ),
    ];
    void dispatch(_TileAction action) {
      switch (action) {
        case _TileAction.tags:
          onEditTags?.call();
        case _TileAction.edit:
          onEdit?.call();
        case _TileAction.export:
          onExport?.call();
        case _TileAction.remove:
          onRemove?.call();
      }
    }

    if (actions.isEmpty) return const SizedBox.shrink();
    if (actions.length == 1) {
      final only = actions.single;
      return IconButton(
        tooltip: exporting
            ? s.text('正在导出${card.name}', 'Exporting ${card.name}')
            : only.label,
        icon: Icon(
          only.icon ?? Icons.more_vert_rounded,
          color: only.destructive
              ? Theme.of(context).colorScheme.error
              : context.nyx.muted,
        ),
        onPressed: exporting ? null : () => dispatch(only.value),
      );
    }
    return IconButton(
      tooltip: exporting
          ? s.text('正在导出${card.name}', 'Exporting ${card.name}')
          : s.text('${card.name}的更多操作', 'More actions for ${card.name}'),
      icon: Icon(Icons.more_vert_rounded, color: context.nyx.muted),
      onPressed: exporting
          ? null
          : () async {
              final action = await showNyxActionSheet<_TileAction>(
                context: context,
                title: card.name,
                actions: actions,
              );
              if (action == null || !context.mounted) return;
              dispatch(action);
            },
    );
  }
}
