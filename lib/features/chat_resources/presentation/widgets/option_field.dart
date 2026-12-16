// 在几个固定选项中选一个的现代底部弹窗选择字段，选项的值可以为空。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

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
    final selected = options.indexWhere((option) => option.$1 == value);
    return NyxSelectField<int?>(
      label: label,
      value: selected < 0 ? null : selected,
      options: [
        for (final (index, option) in options.indexed)
          NyxSelectOption<int?>(value: index, label: option.$2),
      ],
      onChanged: (index) {
        if (index != null) onChanged(options[index].$1);
      },
    );
  }
}
