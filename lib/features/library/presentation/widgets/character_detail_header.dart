// 角色详情页头部：立绘、名字、标签、作者与版本，以及可展开的简介。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/character_card.dart';
import '../../domain/services/character_macros.dart';
import 'character_portrait.dart';

class CharacterDetailHeader extends StatefulWidget {
  const CharacterDetailHeader({
    super.key,
    required this.card,
    required this.tags,
    this.image,
    this.heroMode = false,
  });

  final CharacterCard card;
  final List<String> tags;
  final ImageProvider<Object>? image;
  final bool heroMode;

  @override
  State<CharacterDetailHeader> createState() => _CharacterDetailHeaderState();
}

class _CharacterDetailHeaderState extends State<CharacterDetailHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final card = widget.card;
    final description = previewCharacterText(card, card.description).trim();
    final width = MediaQuery.sizeOf(context).width;
    final portraitHeight = (width * 0.62).clamp(180.0, 260.0);
    final meta = [
      if (card.creator.trim().isNotEmpty)
        (Icons.account_circle_outlined, s.text('作者', 'Creator'), card.creator.trim()),
      if (card.characterVersion.trim().isNotEmpty)
        (Icons.bookmark_outline_rounded, s.text('版本', 'Version'), card.characterVersion.trim()),
    ];

    final openingCount = 1 + card.alternateGreetings.length;
    final archiveMetrics = [
      (
        openingCount.toString().padLeft(2, '0'),
        s.text('开场白', 'OPENINGS'),
      ),
      (
        card.format == CharacterCardFormat.v3
            ? 'V3'
            : card.format == CharacterCardFormat.v2
            ? 'V2'
            : card.format == CharacterCardFormat.v1
            ? 'V1'
            : 'NYX',
        s.text('规范', 'SPEC'),
      ),
      (
        card.hasLorebook ? s.text('已挂载', 'ON') : s.text('无', 'NONE'),
        s.text('世界书', 'LOREBOOK'),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.heroMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: CharacterPortrait(
              name: card.name,
              width: width - 40,
              height: portraitHeight,
              radius: 16,
              image: widget.image,
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, widget.heroMode ? 4 : 12, 20, 0),
          child: Column(
            crossAxisAlignment: widget.heroMode
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            spacing: 10,
            children: [
              if (widget.heroMode)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: nyx.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: nyx.border.withValues(alpha: 0.72),
                      width: 0.75,
                    ),
                  ),
                  child: IntrinsicHeight(
                    child: Row(
                      children: [
                        for (var i = 0; i < archiveMetrics.length; i++) ...[
                          if (i > 0)
                            VerticalDivider(
                              width: 20,
                              thickness: 0.75,
                              color: nyx.border.withValues(alpha: 0.6),
                            ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  archiveMetrics[i].$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                    color: nyx.text,
                                  ),
                                ),
                                Text(
                                  archiveMetrics[i].$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: nyx.muted,
                                    fontSize: 10.5,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (!widget.heroMode) ...[
                Semantics(
                  header: true,
                  child: Text(
                    card.name,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.tags.isNotEmpty)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in widget.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            tag,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: nyx.muted,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
              if (meta.isNotEmpty)
                Wrap(
                  alignment: widget.heroMode
                      ? WrapAlignment.start
                      : WrapAlignment.center,
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    for (final (icon, label, value) in meta)
                      Semantics(
                        label: '$label $value',
                        excludeSemantics: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Icon(icon, size: 16, color: nyx.muted),
                            Flexible(
                              child: Text(
                                value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: nyx.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              if (description.isNotEmpty)
                Material(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Semantics(
                      button: true,
                      expanded: _expanded,
                      hint: _expanded
                          ? s.text('收起简介', 'Collapse description')
                          : s.text('展开简介', 'Expand description'),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Text(
                                  description,
                                  maxLines: _expanded ? null : 4,
                                  overflow: _expanded
                                      ? TextOverflow.visible
                                      : TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.55,
                                  ),
                                ),
                              ),
                              Icon(
                                _expanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: nyx.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
