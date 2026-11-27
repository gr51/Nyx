// 提供规则编辑表单共用的字段输入、枚举选择和输入值解析。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

class RuleFormFields {
  RuleFormFields();

  final _controllers = <String, TextEditingController>{};

  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
  }

  String text(String key) => _controllers[key]?.text.trim() ?? '';
  String rawText(String key) => _controllers[key]?.text ?? '';

  Widget field(
    String key,
    String label, {
    String initial = '',
    int lines = 1,
    bool readOnly = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: _controllers.putIfAbsent(
        key,
        () => TextEditingController(text: initial),
      ),
      readOnly: readOnly,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
    ),
  );

  static Widget choice<T extends Enum>(
    String label,
    T selected,
    List<T> values,
    ValueChanged<T> onChanged, {
    String Function(T)? itemLabel,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<T>(
      initialValue: selected,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final item in values)
          DropdownMenuItem(
            value: item,
            child: Text(itemLabel?.call(item) ?? item.name),
          ),
      ],
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    ),
  );

  static Object? parseValue(String text) {
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      if ('[{"'.contains(text[0])) throw const FormatException('值格式无效');
      return text;
    }
  }

  static String valueText(Object? value) =>
      value == null ? '' : jsonEncode(value);

  int? optionalInt(String key, String label, {bool nonNegative = false}) {
    final input = text(key);
    if (input.isEmpty) return null;
    if (input == '0' && key == 'depth') return 0;
    final parsed = int.tryParse(input);
    if (parsed == null || (nonNegative && parsed < 0)) {
      throw FormatException('$label必须是${nonNegative ? '非负' : ''}整数');
    }
    return parsed;
  }

  num? optionalNum(String key, String label) {
    final input = text(key);
    if (input.isEmpty) return null;
    final parsed = num.tryParse(input);
    if (parsed == null || !parsed.isFinite) {
      throw FormatException('$label必须是有限数字');
    }
    return parsed;
  }
}
