// 定义预览文字配色选项，并提供色板选择与语义反馈控件。
import 'package:material_ui/material_ui.dart';

enum PreviewInk {
  body('正文色'),
  muted('柔和灰'),
  accent('主题色'),
  warm('暖红');

  const PreviewInk(this.label);
  final String label;
  Color resolve(ColorScheme colors) => switch (this) {
    body => colors.onSurface,
    muted => colors.onSurfaceVariant,
    accent => colors.primary,
    warm => colors.error,
  };
}

class PreviewColorControl extends StatelessWidget {
  const PreviewColorControl({
    super.key,
    required this.label,
    required this.selected,
    required this.onChanged,
  });
  final String label;
  final PreviewInk selected;
  final ValueChanged<PreviewInk> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    value: selected.label,
    child: OutlinedButton.icon(
      icon: _Swatch(ink: selected),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        alignment: AlignmentDirectional.centerStart,
      ),
      onPressed: () async {
        final choice = await showDialog<PreviewInk>(
          context: context,
          builder: (dialogContext) => SimpleDialog(
            title: Text(label),
            children: [
              for (final ink in PreviewInk.values)
                ListTile(
                  title: Text(ink.label),
                  leading: _Swatch(ink: ink),
                  selected: selected == ink,
                  trailing: selected == ink ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(dialogContext, ink),
                ),
            ],
          ),
        );
        if (context.mounted && choice != null) onChanged(choice);
      },
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.ink});
  final PreviewInk ink;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ink.resolve(colors),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: const SizedBox.square(dimension: 18),
    );
  }
}
