// 以带有微型画布与气泡缩略图的视觉卡片展示四种主题预设，并用边框与勾选反馈当前选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

/// The same four theme choices in the conversation drawer and appearance page.
class AppearanceThemeGrid extends StatelessWidget {
  const AppearanceThemeGrid({super.key, required this.onSelect});

  final ValueChanged<NyxTheme>? onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 10.0;
      final minimum = 100 + 4 * MediaQuery.textScalerOf(context).scale(12);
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
          backgroundColor: preset.bg,
          foregroundColor: preset.text,
          padding: const EdgeInsets.all(10),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          side: BorderSide(
            color: selected ? current.accent : preset.border,
            width: selected ? 1.5 : 0.75,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            // 微型对话画布缩略图：直观呈现背景、AI 气泡与用户气泡色调
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: preset.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: preset.border.withValues(alpha: 0.65),
                  width: 0.6,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 5,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Container(
                      width: 44,
                      height: 7,
                      decoration: BoxDecoration(
                        color: preset.muted.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Container(
                      width: 34,
                      height: 7,
                      decoration: BoxDecoration(
                        color: preset.accent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(
                    preset.labelFor(NyxStrings.of(context)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: preset.text,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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
          ],
        ),
      ),
    );
  }
}
