// 提供主题、阅读布局与字号的质感快捷卡片及完整外观设置入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'appearance_controls.dart';
import 'appearance_theme_grid.dart';
import 'reading_layout_selector.dart';

class AppearanceQuickControls extends StatelessWidget {
  const AppearanceQuickControls({
    super.key,
    required this.onOpen,
    this.onSelectTheme,
    this.onLayoutChanged,
    this.onReadingSizeChanged,
  });

  final VoidCallback onOpen;
  final ValueChanged<NyxTheme>? onSelectTheme;
  final ValueChanged<NyxLayoutMode>? onLayoutChanged;
  final ValueChanged<double>? onReadingSizeChanged;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const AppearanceSectionHeading('主题'),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: nyx.border, width: 0.9),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: nyx.brightness == Brightness.dark ? 0.16 : 0.03,
                ),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 11,
              children: [
                AppearanceThemeGrid(onSelect: onSelectTheme),
                Divider(height: 1, color: nyx.border.withValues(alpha: 0.7)),
                _QuickControlRow(
                  label: '阅读排版',
                  minimumControlWidth: ReadingLayoutSelector.horizontalWidth(
                    context,
                    compact: true,
                  ),
                  child: ReadingLayoutSelector(
                    compact: true,
                    onChanged: onLayoutChanged,
                  ),
                ),
                _QuickControlRow(
                  label: '正文字号',
                  minimumControlWidth: 122,
                  child: _ReadingSizeStepper(onChanged: onReadingSizeChanged),
                ),
                FilledButton(
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    backgroundColor: colors.surfaceContainerHigh,
                    foregroundColor: nyx.text,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: nyx.border, width: 0.8),
                    ),
                  ),
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(
                        Icons.palette_outlined,
                        size: 17,
                        color: nyx.accent,
                      ),
                      Expanded(
                        child: Text(
                          '外观',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: nyx.text,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: nyx.muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _QuickControlRow extends StatelessWidget {
  const _QuickControlRow({
    required this.label,
    required this.minimumControlWidth,
    required this.child,
  });

  final String label;
  final double minimumControlWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: context.nyx.muted);
    final scaled = MediaQuery.textScalerOf(context).scale(12);
    final caption = Text(label, style: style);
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth >= minimumControlWidth + 4 * scaled + 8
          ? Row(
              spacing: 8,
              children: [
                caption,
                Expanded(child: child),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [caption, child],
            ),
    );
  }
}

class _ReadingSizeStepper extends StatelessWidget {
  const _ReadingSizeStepper({this.onChanged});

  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final size = context.nyx.readingSize;
    final colors = Theme.of(context).colorScheme;
    final style = IconButton.styleFrom(
      backgroundColor: colors.surface,
      minimumSize: const Size(32, 32),
      fixedSize: const Size(32, 32),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: context.nyx.border.withValues(alpha: 0.85),
            width: 0.8,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '减小字号',
                onPressed: onChanged == null || size <= nyxMinReadingSize
                    ? null
                    : () => onChanged!(size - nyxReadingSizeStep),
                style: style,
                icon: const Icon(Icons.remove_rounded, size: 16),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '${(size / nyxDefaultReadingSize * 100).round()}%',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                tooltip: '增大字号',
                onPressed: onChanged == null || size >= nyxMaxReadingSize
                    ? null
                    : () => onChanged!(size + nyxReadingSizeStep),
                style: style,
                icon: const Icon(Icons.add_rounded, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
