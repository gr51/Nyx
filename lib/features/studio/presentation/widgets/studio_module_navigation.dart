// 以紧凑 Bento 网格卡片渲染工坊分组模块与当前状态值，并将导航交由应用回调处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'studio_module_tile.dart';

/// The studio's grouped module links. The app owns all destination routing.
class StudioModuleNavigation extends StatelessWidget {
  const StudioModuleNavigation({super.key, required this.modules});

  final List<StudioModuleTile> modules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final groups = <({String title, List<StudioModuleTile> items})>[];
    for (final module in modules) {
      final heading = module.group ?? '高级资产';
      final last = groups.lastOrNull;
      if (last != null && last.title == heading) {
        last.items.add(module);
      } else {
        groups.add((title: heading, items: [module]));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final minimumTileWidth =
            28 + 4 * MediaQuery.textScalerOf(context).scale(14);
        final columns =
            constraints.maxWidth >= 560 &&
                constraints.maxWidth >= minimumTileWidth * 3 + gap * 2
            ? 3
            : constraints.maxWidth >= 280 &&
                  constraints.maxWidth >= minimumTileWidth * 2 + gap
            ? 2
            : 1;
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        // 统一所有工坊模块卡片高度，避免有无副标题时块大小参差不齐。
        final tileHeight = (92.0 * textScale.clamp(1.0, 1.35)).ceilToDouble();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (groupIndex, section) in groups.indexed) ...[
              if (groupIndex > 0) const SizedBox(height: 20),
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
                child: Semantics(
                  header: true,
                  child: Text(
                    section.title,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: nyx.muted,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final module in section.items)
                    SizedBox(
                      width: tileWidth,
                      height: tileHeight,
                      child: _StudioBentoCard(module: module),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _StudioBentoCard extends StatelessWidget {
  const _StudioBentoCard({required this.module});

  final StudioModuleTile module;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final hasValue = module.value != null && module.value!.isNotEmpty;

    return Material(
      color: nyx.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey<String>(module.title),
        onTap: module.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: nyx.border.withValues(alpha: 0.55),
              width: 0.7,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (module.icon != null)
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: nyx.surfaceAlt,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(module.icon, size: 16, color: nyx.text),
                    )
                  else
                    const SizedBox.shrink(),
                  Icon(
                    Icons.arrow_outward_rounded,
                    size: 14,
                    color: nyx.muted.withValues(alpha: 0.7),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    module.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    hasValue ? module.value! : ' ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: hasValue ? nyx.muted : Colors.transparent,
                    ),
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
