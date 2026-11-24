// 以自适应色板网格展示四种主题预设，并反馈当前选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// The same four theme choices in the conversation drawer and appearance page.
class AppearanceThemeGrid extends StatelessWidget {
  const AppearanceThemeGrid({super.key, required this.onSelect});

  final ValueChanged<NyxTheme>? onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 6.0;
      final minimum = 39 + 4 * MediaQuery.textScalerOf(context).scale(12);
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
    final selected = current.presetId == preset.presetId;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onSelect == null ? null : () => onSelect!(preset),
        style: OutlinedButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          side: BorderSide(
            color: selected ? current.accent : current.border,
            width: selected ? 2 : 1,
          ),
          backgroundColor: current.surface,
          foregroundColor: current.text,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        child: Row(
          spacing: 7,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: preset.bg,
                shape: BoxShape.circle,
                border: Border.all(color: preset.accent, width: 2),
              ),
              child: const SizedBox.square(dimension: 14),
            ),
            Flexible(child: Text(preset.name)),
          ],
        ),
      ),
    );
  }
}
