// 提供主题、阅读布局与字号的快捷调整区及完整外观设置入口。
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const AppearanceSectionHeading('主题'),
        DecoratedBox(
          decoration: BoxDecoration(
            color: nyx.surfaceAlt,
            border: Border.all(color: nyx.border),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                AppearanceThemeGrid(onSelect: onSelectTheme),
                const Divider(height: 1),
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  child: Row(
                    spacing: 7,
                    children: [
                      const Icon(Icons.auto_awesome_rounded, size: 16),
                      Expanded(
                        child: Text(
                          '外观',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: nyx.accentText,
                          ),
                        ),
                      ),
                      const Icon(Icons.arrow_forward_rounded, size: 16),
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
    final style = IconButton.styleFrom(
      backgroundColor: context.nyx.surface,
      padding: EdgeInsets.zero,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconButton(
          tooltip: '减小字号',
          onPressed: onChanged == null || size <= nyxMinReadingSize
              ? null
              : () => onChanged!(size - nyxReadingSizeStep),
          style: style,
          icon: const Icon(Icons.remove_rounded, size: 17),
        ),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '${(size / nyxDefaultReadingSize * 100).round()}%',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        IconButton(
          tooltip: '增大字号',
          onPressed: onChanged == null || size >= nyxMaxReadingSize
              ? null
              : () => onChanged!(size + nyxReadingSizeStep),
          style: style,
          icon: const Icon(Icons.add_rounded, size: 17),
        ),
      ],
    );
  }
}
