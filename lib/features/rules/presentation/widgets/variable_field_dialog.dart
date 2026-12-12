// 提供规则变量字段的类型、默认值、范围和派生表达式编辑表单。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/variable_schema.dart';
import 'rule_form_fields.dart';

class VariableFieldDialog extends StatefulWidget {
  const VariableFieldDialog({
    super.key,
    this.field,
    this.existingKeys = const {},
  });

  final VariableFieldSchema? field;
  final Set<String> existingKeys;

  @override
  State<VariableFieldDialog> createState() => _VariableFieldDialogState();
}

class _VariableFieldDialogState extends State<VariableFieldDialog> {
  final _fields = RuleFormFields();
  late var _type = widget.field?.type ?? VariableValueType.number;
  late var _readOnly = widget.field?.readOnly ?? false;
  String? _error;

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  void _submit() {
    final s = NyxStrings.of(context);
    try {
      final key = _fields.text('key');
      if (key.isEmpty) {
        throw FormatException(s.text('请输入变量键', 'Please enter a variable key'));
      }
      if (widget.field == null && widget.existingKeys.contains(key)) {
        throw FormatException(s.text('变量键已存在', 'Variable key already exists'));
      }
      final label = _fields.text('label');
      final expression = _fields.text('expression');
      final initial = _fields.text('default');
      final value = _type == VariableValueType.string
          ? (initial.isEmpty ? null : _fields.rawText('default'))
          : RuleFormFields.parseValue(initial, strings: s);
      final field = VariableFieldSchema(
        key: key,
        label: label.isEmpty ? key : label,
        type: _type,
        defaultValue: value,
        minValue: _type == VariableValueType.number
            ? _fields.optionalNum('min', s.text('最小值', 'Minimum'), strings: s)
            : null,
        maxValue: _type == VariableValueType.number
            ? _fields.optionalNum('max', s.text('最大值', 'Maximum'), strings: s)
            : null,
        derivedExpression: expression.isEmpty ? null : expression,
        readOnly: _readOnly,
      );
      VariableSchemaSet(id: 'field', fields: [field]).validate();
      Navigator.pop(context, field);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final s = NyxStrings.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(
        field == null
            ? s.text('新增变量字段', 'Add Variable Field')
            : s.text('编辑变量字段', 'Edit Variable Field'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fields.field(
            'key',
            s.text('变量键', 'Variable Key'),
            initial: field?.key ?? '',
            readOnly: field != null,
          ),
          _fields.field(
            'label',
            s.text('显示名称', 'Display Name'),
            initial: field?.label ?? '',
          ),
          RuleFormFields.choice(
            s.text('类型', 'Type'),
            _type,
            VariableValueType.values,
            (value) {
              setState(() => _type = value);
            },
          ),
          _fields.field(
            'default',
            _type == VariableValueType.list || _type == VariableValueType.object
                ? s.text('默认值（JSON）', 'Default Value (JSON)')
                : s.text('默认值', 'Default Value'),
            initial: field?.type == VariableValueType.string
                ? field?.defaultValue?.toString() ?? ''
                : RuleFormFields.valueText(field?.defaultValue),
          ),
          if (_type == VariableValueType.number) ...[
            _fields.field(
              'min',
              s.text('最小值', 'Minimum'),
              initial: field?.minValue?.toString() ?? '',
            ),
            _fields.field(
              'max',
              s.text('最大值', 'Maximum'),
              initial: field?.maxValue?.toString() ?? '',
            ),
          ],
          _fields.field(
            'expression',
            s.text('派生表达式', 'Derived Expression'),
            initial: field?.derivedExpression ?? '',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.text('只读', 'Read-only')),
            value: _readOnly,
            onChanged: (value) => setState(() => _readOnly = value),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(s.save)),
      ],
    );
  }
}
