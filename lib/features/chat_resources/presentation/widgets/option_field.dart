// 在几个固定选项中选一个的下拉字段，选项的值可以为空。
import 'package:material_ui/material_ui.dart';

class OptionField<T> extends StatelessWidget {
  const OptionField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;

  /// Every value that can be chosen with what it is called; [value] is one
  /// of them.
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Chosen by position, so that a null value is a choice like any other.
    final selected = options.indexWhere((option) => option.$1 == value);
    return DropdownButtonFormField<int>(
      key: ValueKey((selected, value)),
      initialValue: selected < 0 ? null : selected,
      isExpanded: true,
      borderRadius: BorderRadius.circular(14),
      dropdownColor: colors.surface,
      iconEnabledColor: colors.onSurfaceVariant,
      iconDisabledColor: colors.onSurfaceVariant.withValues(alpha: 0.38),
      style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurface),
      icon: const Icon(Icons.keyboard_arrow_down_rounded),
      decoration: InputDecoration(labelText: label),
      selectedItemBuilder: (context) => [
        for (final option in options)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              option.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      items: [
        for (final (index, option) in options.indexed)
          DropdownMenuItem(
            value: index,
            child: Text(
              option.$2,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (index) {
        if (index != null) onChanged(options[index].$1);
      },
    );
  }
}
