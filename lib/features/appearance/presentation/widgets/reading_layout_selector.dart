// 提供气泡、小说与视觉小说阅读模式的自适应分段选择器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
    return 3 * ((compact ? 4 : 6) * textSize + 14);
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return LayoutBuilder(
      builder: (context, constraints) {
        final vertical =
            constraints.maxWidth < horizontalWidth(context, compact: compact);
        return SegmentedButton<NyxLayoutMode>(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          // Vertical segments size to their labels in the scrolling controls.
          expandedInsets: vertical ? null : EdgeInsets.zero,
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            foregroundColor: nyx.muted,
            backgroundColor: nyx.surface,
            selectedForegroundColor: nyx.accentText,
            selectedBackgroundColor: nyx.accent,
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
            minimumSize: const Size(0, 44),
            side: BorderSide(color: nyx.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            textStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          segments: [
            for (final mode in NyxLayoutMode.values)
              ButtonSegment(
                value: mode,
                label: Text(switch (mode) {
                  NyxLayoutMode.bubble => compact ? '气泡' : '气泡模式',
                  NyxLayoutMode.novel => compact ? '小说' : '小说模式',
                  NyxLayoutMode.galgame => compact ? '视觉小说' : '视觉小说模式',
                }),
              ),
          ],
          selected: {nyx.layoutMode},
          onSelectionChanged: onChanged == null
              ? null
              : (selection) => onChanged!(selection.single),
        );
      },
    );
  }
}
