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
    // Chosen by position, so that a null value is a choice like any other.
    final selected = options.indexWhere((option) => option.$1 == value);
    return DropdownButtonFormField<int>(
      key: ValueKey((selected, value)),
      initialValue: selected < 0 ? null : selected,
      isExpanded: true,
      borderRadius: BorderRadius.circular(14),
      icon: const Icon(Icons.keyboard_arrow_down_rounded),
      decoration: InputDecoration(labelText: label),
      items: [
        for (final (index, option) in options.indexed)
          DropdownMenuItem(value: index, child: Text(option.$2)),
      ],
      onChanged: (index) {
        if (index != null) onChanged(options[index].$1);
      },
    );
  }
}
