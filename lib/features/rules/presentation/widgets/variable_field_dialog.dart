// 提供规则变量字段的类型、默认值、范围和派生表达式编辑表单。
import 'package:material_ui/material_ui.dart';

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
    try {
      final key = _fields.text('key');
      if (key.isEmpty) throw const FormatException('请输入变量键');
      if (widget.field == null && widget.existingKeys.contains(key)) {
        throw const FormatException('变量键已存在');
      }
      final label = _fields.text('label');
      final expression = _fields.text('expression');
      final initial = _fields.text('default');
      final value = _type == VariableValueType.string
          ? (initial.isEmpty ? null : _fields.rawText('default'))
          : RuleFormFields.parseValue(initial);
      final field = VariableFieldSchema(
        key: key,
        label: label.isEmpty ? key : label,
        type: _type,
        defaultValue: value,
        minValue: _type == VariableValueType.number
            ? _fields.optionalNum('min', '最小值')
            : null,
        maxValue: _type == VariableValueType.number
            ? _fields.optionalNum('max', '最大值')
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
    return AlertDialog(
      scrollable: true,
      title: Text(field == null ? '新增变量字段' : '编辑变量字段'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fields.field(
            'key',
            '变量键',
            initial: field?.key ?? '',
            readOnly: field != null,
          ),
          _fields.field('label', '显示名称', initial: field?.label ?? ''),
          RuleFormFields.choice('类型', _type, VariableValueType.values, (value) {
            setState(() => _type = value);
          }),
          _fields.field(
            'default',
            _type == VariableValueType.list || _type == VariableValueType.object
                ? '默认值（JSON）'
                : '默认值',
            initial: field?.type == VariableValueType.string
                ? field?.defaultValue?.toString() ?? ''
                : RuleFormFields.valueText(field?.defaultValue),
          ),
          if (_type == VariableValueType.number) ...[
            _fields.field(
              'min',
              '最小值',
              initial: field?.minValue?.toString() ?? '',
            ),
            _fields.field(
              'max',
              '最大值',
              initial: field?.maxValue?.toString() ?? '',
            ),
          ],
          _fields.field(
            'expression',
            '派生表达式',
            initial: field?.derivedExpression ?? '',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('只读'),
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
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
