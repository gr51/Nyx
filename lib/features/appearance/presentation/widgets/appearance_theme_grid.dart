// 以视觉双色色卡展示四种主题预设，并用轻柔描边与勾选反馈当前选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// The same four theme choices in the conversation drawer and appearance page.
class AppearanceThemeGrid extends StatelessWidget {
  const AppearanceThemeGrid({super.key, required this.onSelect});

  final ValueChanged<NyxTheme>? onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final minimum = 42 + 4 * MediaQuery.textScalerOf(context).scale(12);
      final width = constraints.maxWidth >= 2 * minimum + gap
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final preset in NyxTheme.allPresets)
            SizedBox(
              width: width,
              child: _ThemeSwatch(preset: preset, onSelect: onSelect),
            ),
        ],
      );
    },
  );
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.preset, required this.onSelect});

  final NyxTheme preset;
  final ValueChanged<NyxTheme>? onSelect;

  @override
  Widget build(BuildContext context) {
    final current = context.nyx;
    final colors = Theme.of(context).colorScheme;
    final selected = current.presetId == preset.presetId;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onSelect == null ? null : () => onSelect!(preset),
        style: OutlinedButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(
            color: selected ? current.accent : current.border,
            width: selected ? 1.5 : 0.9,
          ),
          backgroundColor: selected
              ? current.accent.withValues(alpha: 0.08)
              : colors.surfaceContainerLow,
          foregroundColor: current.text,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        child: Row(
          spacing: 8,
          children: [
            SizedBox(
              width: 22,
              height: 16,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  PositionedDirectional(
                    start: 0,
                    top: 1,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: preset.bg,
                        shape: BoxShape.circle,
                        border: Border.all(color: preset.border),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    start: 8,
                    top: 1,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: preset.accent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: preset.surface,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Text(
                preset.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: current.text,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            if (selected)
              Icon(
                Icons.check_circle_rounded,
                size: 15,
                color: current.accent,
              ),
          ],
        ),
      ),
    );
  }
}
