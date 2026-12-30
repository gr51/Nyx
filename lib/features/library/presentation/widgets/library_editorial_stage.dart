// 杂志画廊式角色卡与舞台视图：大画幅立绘、编辑部排版与横向视差切换。
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/platform/local_image_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/services/character_macros.dart';
import 'character_portrait.dart';

/// 横向视差画廊视图，让当前聚焦的角色卡成为大画幅视觉舞台。
class LibraryEditorialStage extends StatefulWidget {
  const LibraryEditorialStage({
    super.key,
    required this.characters,
    required this.onSelect,
    required this.isFavoriteFor,
    required this.tagsFor,
    required this.onFavoriteFor,
    required this.onEditTagsFor,
    required this.onExportFor,
    required this.onEditFor,
    required this.onRemoveFor,
    required this.chooseExportFormat,
    required this.exportEnabled,
    required this.exportingId,
  });

  final List<CharacterCard> characters;
  final ValueChanged<CharacterCard> onSelect;
  final bool Function(CharacterCard) isFavoriteFor;
  final List<String> Function(CharacterCard) tagsFor;
  final VoidCallback? Function(CharacterCard) onFavoriteFor;
  final VoidCallback? Function(CharacterCard) onEditTagsFor;
  final ValueChanged<CharacterCard>? Function(CharacterCard) onExportFor;
  final VoidCallback? Function(CharacterCard) onEditFor;
  final VoidCallback? Function(CharacterCard) onRemoveFor;
  final bool chooseExportFormat;
  final bool exportEnabled;
  final String? exportingId;

  @override
  State<LibraryEditorialStage> createState() => _LibraryEditorialStageState();
}

class _LibraryEditorialStageState extends State<LibraryEditorialStage> {
  late final PageController _pageController = PageController(
    viewportFraction: 0.84,
  );
  double _page = 0;
  int _lastHapticIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_pageController.hasClients) return;
    final next = _pageController.page ?? 0;
    final rounded = next.round();
    if (rounded != _lastHapticIndex &&
        rounded >= 0 &&
        rounded < widget.characters.length) {
      _lastHapticIndex = rounded;
      HapticFeedback.selectionClick();
    }
    if ((next - _page).abs() > 0.002) {
      setState(() => _page = next);
    }
  }

  @override
  void didUpdateWidget(covariant LibraryEditorialStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.characters.isEmpty) {
      _page = 0;
    } else if (_page >= widget.characters.length) {
      _page = (widget.characters.length - 1).toDouble();
    }
  }

  @override
  void dispose() {
    _pageController.removeListener(_onScroll);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final count = widget.characters.length;
    final activeIndex = count == 0 ? 0 : _page.round().clamp(0, count - 1);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final stageHeight = (screenHeight * 0.56).clamp(380.0, 540.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                (activeIndex + 1).toString().padLeft(2, '0'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -1.0,
                  height: 1.0,
                ),
              ),
              Text(
                ' / ${count.toString().padLeft(2, '0')}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nyx.muted,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: stageHeight,
          child: PageView.builder(
            controller: _pageController,
            physics: const BouncingScrollPhysics(),
            itemCount: count,
            itemBuilder: (context, index) {
              final card = widget.characters[index];
              final delta = (index - _page).clamp(-1.5, 1.5);
              final absDelta = delta.abs();
              final scale = (1.0 - absDelta * 0.075).clamp(0.88, 1.0);
              final yOffset = absDelta * 18.0;
              final opacity = (1.0 - absDelta * 0.28).clamp(0.58, 1.0);
              return Transform.translate(
                offset: Offset(0, yOffset),
                child: Transform.scale(
                  scale: scale,
                  child: Opacity(
                    opacity: opacity,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: _EditorialPosterCard(
                        key: ValueKey('stage_${card.id}'),
                        card: card,
                        index: index,
                        parallax: delta,
                        isFavorite: widget.isFavoriteFor(card),
                        tags: widget.tagsFor(card),
                        onSelect: () => widget.onSelect(card),
                        onFavorite: widget.onFavoriteFor(card),
                        onEditTags: widget.onEditTagsFor(card),
                        onExport: widget.onExportFor(card),
                        onEdit: widget.onEditFor(card),
                        onRemove: widget.onRemoveFor(card),
                        chooseExportFormat: widget.chooseExportFormat,
                        exportEnabled: widget.exportEnabled,
                        exporting: widget.exportingId == card.id,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (count > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
            child: _EditorialProgressRail(
              count: count,
              page: _page,
              activeColor: theme.colorScheme.primary,
              trackColor: nyx.border.withValues(alpha: 0.5),
            ),
          ),
      ],
    );
  }
}

class _EditorialProgressRail extends StatelessWidget {
  const _EditorialProgressRail({
    required this.count,
    required this.page,
    required this.activeColor,
    required this.trackColor,
  });

  final int count;
  final double page;
  final Color activeColor;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    final progress = count <= 1 ? 1.0 : (page / (count - 1)).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final thumbWidth = math.max(28.0, totalWidth / math.max(count, 3));
        final left = (totalWidth - thumbWidth) * progress;
        return SizedBox(
          height: 3,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: trackColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Positioned(
                left: left,
                top: 0,
                bottom: 0,
                width: thumbWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: activeColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EditorialPosterCard extends StatelessWidget {
  const _EditorialPosterCard({
    super.key,
    required this.card,
    required this.index,
    required this.parallax,
    required this.isFavorite,
    required this.tags,
    required this.onSelect,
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
  final int index;
  final double parallax;
  final bool isFavorite;
  final List<String> tags;
  final VoidCallback onSelect;
  final VoidCallback? onFavorite;
  final VoidCallback? onEditTags;
  final ValueChanged<CharacterCard>? onExport;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;
  final bool chooseExportFormat;
  final bool exportEnabled;
  final bool exporting;

  static String _cleanPreview(String raw) {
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
    final preview = _cleanPreview(previewCharacterText(card, card.description));
    final visibleTags = tags.isNotEmpty ? tags : card.tags;
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: nyx.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      elevation: isDark ? 0 : 8,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      child: InkWell(
        onTap: onSelect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 背景立绘层，带轻微水平视差位移与 Hero 共享元素过渡。
            Hero(
              tag: 'character-portrait:${card.id}',
              child: path != null
                  ? Transform.scale(
                      scale: 1.08,
                      child: FractionalTranslation(
                        translation: Offset(parallax * -0.06, 0),
                        child: Image(
                          image: localImageProvider(path),
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          errorBuilder: (_, _, _) => _PosterFallback(card: card),
                        ),
                      ),
                    )
                  : _PosterFallback(card: card),
            ),

            // 顶部极淡暗角，保证右上角操作按钮可读。
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.24, 0.56, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.34),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.18),
                      Colors.black.withValues(alpha: 0.86),
                    ],
                  ),
                ),
              ),
            ),

            // 细微边框勾勒海报轮廓。
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.24),
                      width: 0.8,
                    ),
                  ),
                ),
              ),
            ),

            // 顶部序号 + 收藏/更多操作。
            Positioned(
              top: 14,
              left: 16,
              right: 12,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.36),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.2),
                        width: 0.6,
                      ),
                    ),
                    child: Text(
                      'NO.${(index + 1).toString().padLeft(2, '0')}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.92),
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w600,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (onFavorite != null)
                    _FrostedIconButton(
                      icon: isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      iconColor: isFavorite
                          ? const Color(0xFFFFD166)
                          : Colors.white,
                      tooltip: isFavorite
                          ? NyxStrings.tr(context, '取消收藏', 'Unfavorite')
                          : NyxStrings.tr(context, '收藏', 'Favorite'),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        onFavorite!();
                      },
                    ),
                  const SizedBox(width: 6),
                  _PosterMenuButton(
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
            ),

            // 底部编辑部排版信息层。
            Positioned(
              left: 20,
              right: 20,
              bottom: 20,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (visibleTags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in visibleTags.take(3))
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.24),
                                  width: 0.6,
                                ),
                              ),
                              child: Text(
                                tag,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.94),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Text(
                    card.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                      letterSpacing: -0.4,
                    ),
                  ),
                  if (preview.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.78),
                        height: 1.45,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (card.creator.trim().isNotEmpty)
                        Expanded(
                          child: Text(
                            card.creator.trim().toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.white.withValues(alpha: 0.62),
                              letterSpacing: 1.1,
                              fontSize: 10.5,
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Text(
                              NyxStrings.tr(context, '进入对话', 'ENTER'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.black,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                              ),
                            ),
                            const Icon(
                              Icons.arrow_forward_rounded,
                              size: 13,
                              color: Colors.black,
                            ),
                          ],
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
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback({required this.card});

  final CharacterCard card;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.42),
            const Color(0xFF14181F),
          ],
        ),
      ),
      child: Center(
        child: CharacterPortrait(
          name: card.name,
          width: 96,
          height: 96,
          radius: 48,
          showZoomIcon: false,
        ),
      ),
    );
  }
}

class _FrostedIconButton extends StatelessWidget {
  const _FrostedIconButton({
    required this.icon,
    required this.iconColor,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final Color iconColor;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.36),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        padding: EdgeInsets.zero,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: Tween<double>(begin: 0.72, end: 1.0).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Icon(
            icon,
            key: ValueKey(icon),
            size: 18,
            color: iconColor,
          ),
        ),
      ),
    );
  }
}

enum _PosterAction { editTags, edit, export, remove }

class _PosterMenuButton extends StatelessWidget {
  const _PosterMenuButton({
    required this.card,
    required this.exportLabel,
    required this.exporting,
    this.onEditTags,
    this.onEdit,
    this.onExport,
    this.onRemove,
  });

  final CharacterCard card;
  final String exportLabel;
  final bool exporting;
  final VoidCallback? onEditTags;
  final VoidCallback? onEdit;
  final VoidCallback? onExport;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final actions = <NyxSheetAction<_PosterAction>>[
      if (onEditTags != null)
        NyxSheetAction(
          value: _PosterAction.editTags,
          label: s.text('编辑标签', 'Edit tags'),
          icon: Icons.label_outline_rounded,
        ),
      if (onEdit != null)
        NyxSheetAction(
          value: _PosterAction.edit,
          label: s.text('编辑角色', 'Edit character'),
          icon: Icons.edit_outlined,
        ),
      if (onExport != null)
        NyxSheetAction(
          value: _PosterAction.export,
          label: exportLabel,
          icon: Icons.file_upload_outlined,
        ),
      if (onRemove != null)
        NyxSheetAction(
          value: _PosterAction.remove,
          label: s.text('移入回收站', 'Move to trash'),
          icon: Icons.delete_outline_rounded,
          destructive: true,
        ),
    ];
    if (actions.isEmpty) return const SizedBox.shrink();
    void dispatch(_PosterAction action) {
      switch (action) {
        case _PosterAction.editTags:
          onEditTags?.call();
        case _PosterAction.edit:
          onEdit?.call();
        case _PosterAction.export:
          onExport?.call();
        case _PosterAction.remove:
          onRemove?.call();
      }
    }

    return Material(
      color: Colors.black.withValues(alpha: 0.36),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: exporting
          ? const SizedBox(
              width: 34,
              height: 34,
              child: Padding(
                padding: EdgeInsets.all(9),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            )
          : SizedBox(
              width: 34,
              height: 34,
              child: actions.length == 1
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      color: Colors.white,
                      tooltip: actions.single.label,
                      icon: Icon(
                        actions.single.icon ?? Icons.more_vert_rounded,
                      ),
                      onPressed: () => dispatch(actions.single.value),
                    )
                  : IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      color: Colors.white,
                      tooltip: s.text(
                        '${card.name}的更多操作',
                        'More actions for ${card.name}',
                      ),
                      icon: const Icon(Icons.more_vert_rounded),
                      onPressed: () async {
                        final action = await showNyxActionSheet<_PosterAction>(
                          context: context,
                          title: card.name,
                          actions: actions,
                        );
                        if (action == null || !context.mounted) return;
                        dispatch(action);
                      },
                    ),
            ),
    );
  }
}
