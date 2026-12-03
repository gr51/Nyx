// 提供气泡、小说与视觉小说阅读模式的胶囊滑槽分段选择器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ReadingLayoutSelector extends StatelessWidget {
  const ReadingLayoutSelector({
    super.key,
    this.compact = false,
    this.onChanged,
  });

  final bool compact;
  final ValueChanged<NyxLayoutMode>? onChanged;

  static double horizontalWidth(BuildContext context, {required bool compact}) {
    final textSize = MediaQuery.textScalerOf(context).scale(12);
    return 3 * ((compact ? 4 : 6) * textSize + 18);
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final colors = Theme.of(context).colorScheme;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    return LayoutBuilder(
      builder: (context, constraints) {
        final vertical =
            constraints.maxWidth < horizontalWidth(context, compact: compact);
        final items = [
          for (final mode in NyxLayoutMode.values)
            _LayoutOption(
              label: switch (mode) {
                NyxLayoutMode.bubble => compact ? '气泡' : '气泡模式',
                NyxLayoutMode.novel => compact ? '小说' : '小说模式',
                NyxLayoutMode.galgame => compact ? '视觉小说' : '视觉小说模式',
              },
              compact: compact,
              selected: nyx.layoutMode == mode,
              duration: duration,
              onTap: onChanged == null ? null : () => onChanged!(mode),
            ),
        ];
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: nyx.border.withValues(alpha: 0.85),
              width: 0.8,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: vertical
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 3,
                    children: items,
                  )
                : Row(
                    spacing: 3,
                    children: [
                      for (final item in items) Expanded(child: item),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _LayoutOption extends StatelessWidget {
  const _LayoutOption({
    required this.label,
    required this.compact,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool compact;
  final bool selected;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        duration: duration,
        curve: NyxMotion.curve,
        decoration: BoxDecoration(
          color: selected ? nyx.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: selected
              ? Border.all(
                  color: nyx.border.withValues(alpha: 0.9),
                  width: 0.8,
                )
              : null,
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: nyx.brightness == Brightness.dark ? 0.25 : 0.06,
                    ),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: compact ? 40 : 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 12,
                      color: selected ? nyx.text : nyx.muted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
