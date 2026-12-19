// 提供规则编辑表单共用的字段输入、枚举选择和输入值解析。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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
    child: _RuleChoiceField<T>(
      label: label,
      selected: selected,
      values: values,
      onChanged: onChanged,
      itemLabel: itemLabel,
    ),
  );

  static Object? parseValue(String text, {NyxStrings? strings}) {
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      if ('[{"'.contains(text[0])) {
        throw FormatException(
          strings?.text('值格式无效', 'Invalid value format') ?? '值格式无效',
        );
      }
      return text;
    }
  }

  static String valueText(Object? value) =>
      value == null ? '' : jsonEncode(value);

  int? optionalInt(
    String key,
    String label, {
    bool nonNegative = false,
    NyxStrings? strings,
  }) {
    final input = text(key);
    if (input.isEmpty) return null;
    if (input == '0' && key == 'depth') return 0;
    final parsed = int.tryParse(input);
    if (parsed == null || (nonNegative && parsed < 0)) {
      throw FormatException(
        strings?.text(
              '$label必须是${nonNegative ? '非负' : ''}整数',
              nonNegative
                  ? '$label must be a non-negative integer'
                  : '$label must be an integer',
            ) ??
            '$label必须是${nonNegative ? '非负' : ''}整数',
      );
    }
    return parsed;
  }

  num? optionalNum(String key, String label, {NyxStrings? strings}) {
    final input = text(key);
    if (input.isEmpty) return null;
    final parsed = num.tryParse(input);
    if (parsed == null || !parsed.isFinite) {
      throw FormatException(
        strings?.text('$label必须是有限数字', '$label must be a finite number') ??
            '$label必须是有限数字',
      );
    }
    return parsed;
  }
}

class _RuleChoiceField<T extends Enum> extends StatelessWidget {
  const _RuleChoiceField({
    required this.label,
    required this.selected,
    required this.values,
    required this.onChanged,
    this.itemLabel,
  });

  final String label;
  final T selected;
  final List<T> values;
  final ValueChanged<T> onChanged;
  final String Function(T)? itemLabel;

  String _textOf(T value) => itemLabel?.call(value) ?? value.name;

  Future<void> _pick(BuildContext context) async {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final picked = await showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(label, style: theme.textTheme.titleMedium),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.7),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < values.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              color: nyx.border.withValues(alpha: 0.45),
                            ),
                          ListTile(
                            minTileHeight: 48,
                            selected: values[i] == selected,
                            selectedTileColor: nyx.accent.withValues(alpha: 0.10),
                            title: Text(
                              _textOf(values[i]),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: values[i] == selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: values[i] == selected
                                    ? nyx.accent
                                    : nyx.text,
                              ),
                            ),
                            trailing: values[i] == selected
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 18,
                                    color: nyx.accent,
                                  )
                                : null,
                            onTap: () => Navigator.pop(sheetContext, values[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != selected) {
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(14),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 11,
          ),
          border:
              theme.inputDecorationTheme.border ??
              const OutlineInputBorder(),
          suffixIcon: Icon(
            Icons.unfold_more_rounded,
            size: 18,
            color: nyx.muted,
          ),
        ),
        child: Text(
          _textOf(selected),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(color: nyx.text),
        ),
      ),
    );
  }
}
