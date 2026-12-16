// 编辑规则条件和动作参数，包含提示词位置预算及生成输出意图。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/models/rule_prompt_contribution.dart';
import '../../domain/models/variable_schema.dart';
import 'rule_form_fields.dart';

class RuleConditionDialog extends StatefulWidget {
  const RuleConditionDialog({super.key, this.condition});
  final RuleCondition? condition;

  @override
  State<RuleConditionDialog> createState() => _RuleConditionDialogState();
}

class _RuleConditionDialogState extends State<RuleConditionDialog> {
  final _fields = RuleFormFields();
  late var _operator = widget.condition?.operator ?? RuleConditionOperator.eq;
  String? _error;

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  void _submit() {
    final s = NyxStrings.of(context);
    try {
      final path = _fields.text('path');
      if (path.isEmpty) {
        throw FormatException(s.text('请输入条件字段', 'Please enter a condition field'));
      }
      final condition = RuleCondition(
        path: path,
        operator: _operator,
        value: _operator == RuleConditionOperator.exists
            ? null
            : RuleFormFields.parseValue(_fields.text('value'), strings: s),
      );
      Navigator.pop(context, condition);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(s.text('规则条件', 'Rule Condition')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fields.field(
            'path',
            s.text('字段（如 variables.hp、messageText）', 'Field (e.g. variables.hp, messageText)'),
            initial: widget.condition?.path ?? '',
          ),
          RuleFormFields.choice(
            s.text('运算符', 'Operator'),
            _operator,
            RuleConditionOperator.values,
            (value) => setState(() => _operator = value),
          ),
          if (_operator != RuleConditionOperator.exists)
            _fields.field(
              'value',
              s.text('比较值（支持 JSON）', 'Value (JSON supported)'),
              initial: RuleFormFields.valueText(widget.condition?.value),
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
        FilledButton(onPressed: _submit, child: Text(s.confirm)),
      ],
    );
  }
}

class RuleActionDialog extends StatefulWidget {
  const RuleActionDialog({super.key, this.action});
  final RuleAction? action;

  @override
  State<RuleActionDialog> createState() => _RuleActionDialogState();
}

class _RuleActionDialogState extends State<RuleActionDialog> {
  final _fields = RuleFormFields();
  late var _type = widget.action?.type ?? RuleActionType.emitPromptContribution;
  late var _position =
      widget.action?.position ?? RulePromptPosition.afterSystem;
  late var _mode = widget.action?.generationMode ?? RuleGenerationMode.normal;
  late var _output =
      widget.action?.generationOutput ?? RuleGenerationOutput.text;
  late var _once = widget.action?.once ?? false;
  late var _stream = widget.action?.stream ?? false;
  String? _error;

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  void _submit() {
    final s = NyxStrings.of(context);
    try {
      final target = _fields.text('target');
      final content = _fields.rawText('value');
      final action = switch (_type) {
        RuleActionType.setVariable => RuleAction.setVariable(
          key: target,
          value: RuleFormFields.parseValue(content.trim(), strings: s),
        ),
        RuleActionType.incrementVariable => RuleAction.incrementVariable(
          key: target,
          delta:
              parseRuleNumber(content) ??
              (throw FormatException(s.text('增量必须是数字', 'Delta must be a number'))),
        ),
        RuleActionType.clampVariable => RuleAction.clampVariable(
          key: target,
          minValue: _fields.optionalNum('min', s.text('最小值', 'Minimum'), strings: s),
          maxValue: _fields.optionalNum('max', s.text('最大值', 'Maximum'), strings: s),
        ),
        RuleActionType.emitPromptContribution =>
          RuleAction.emitPromptContribution(
            id: target.isEmpty
                ? 'prompt_${DateTime.now().microsecondsSinceEpoch}'
                : target,
            content: content,
            position: _position,
            depth:
                _fields.optionalInt(
                  'depth',
                  s.text('深度', 'Depth'),
                  nonNegative: true,
                  strings: s,
                ) ??
                0,
            order:
                _fields.optionalInt('order', s.text('顺序', 'Order'), strings: s) ??
                100,
            tokenBudget: _fields.optionalInt(
              'budget',
              s.text('预算', 'Budget'),
              nonNegative: true,
              strings: s,
            ),
            once: _once,
          ),
        RuleActionType.emitNotice => RuleAction.emitNotice(message: content),
        RuleActionType.requestGeneration => RuleAction.requestGeneration(
          prompt: content,
          mode: _mode,
          stream: _stream,
          output: _output,
          jsonSchema: _output == RuleGenerationOutput.jsonSchema
              ? _schema(s)
              : null,
        ),
        RuleActionType.blockSend => RuleAction.blockSend(
          reason: content.trim().isEmpty
              ? s.text('已被规则阻止发送', 'Blocked from sending by rule')
              : content.trim(),
        ),
        RuleActionType.rewriteOutput => RuleAction.rewriteOutput(
          find: target.isEmpty ? null : target,
          replacement: content,
        ),
        RuleActionType.insertMessage => RuleAction.insertMessage(
          role: target.isEmpty ? 'system' : target,
          content: content,
        ),
      };
      RulePack(
        id: 'validate',
        name: 'validate',
        variableSchema: const VariableSchemaSet(id: 'validate'),
        rules: [
          RuleDefinition(
            id: 'validate',
            name: 'validate',
            trigger: RuleTriggerEvent.beforeSend,
            actions: [action],
          ),
        ],
      ).validate();
      Navigator.pop(context, action);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Map<String, Object?> _schema(NyxStrings s) {
    final decoded = jsonDecode(_fields.text('schema'));
    if (decoded is! Map<String, Object?> || decoded.isEmpty) {
      throw FormatException(
        s.text('输出 Schema 必须是非空 JSON 对象', 'Output Schema must be a non-empty JSON object'),
      );
    }
    return decoded;
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final s = NyxStrings.of(context);
    final variableAction =
        _type == RuleActionType.setVariable ||
        _type == RuleActionType.incrementVariable ||
        _type == RuleActionType.clampVariable;
    return AlertDialog(
      scrollable: true,
      title: Text(s.text('规则动作', 'Rule Action')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RuleFormFields.choice(
            s.text('动作', 'Action'),
            _type,
            RuleActionType.values,
            (value) => setState(() => _type = value),
          ),
          if (variableAction ||
              _type == RuleActionType.emitPromptContribution ||
              _type == RuleActionType.rewriteOutput ||
              _type == RuleActionType.insertMessage)
            _fields.field(
              'target',
              switch (_type) {
                RuleActionType.emitPromptContribution =>
                  s.text('片段标识', 'Fragment ID'),
                RuleActionType.rewriteOutput =>
                  s.text('待替换文本（留空则整段替换）', 'Text to replace (leave empty to replace all)'),
                RuleActionType.insertMessage =>
                  s.text('角色（system/assistant/user）', 'Role (system/assistant/user)'),
                _ => s.text('变量键', 'Variable Key'),
              },
              initial: action?.target ?? '',
            ),
          if (_type != RuleActionType.clampVariable)
            _fields.field(
              'value',
              switch (_type) {
                RuleActionType.setVariable =>
                  s.text('值（支持 JSON）', 'Value (JSON supported)'),
                RuleActionType.incrementVariable => s.text('增量', 'Delta'),
                RuleActionType.blockSend => s.text('拦截提示', 'Block Notice'),
                RuleActionType.rewriteOutput => s.text('替换内容', 'Replacement'),
                _ => s.text('内容', 'Content'),
              },
              initial: action?.type == RuleActionType.setVariable
                  ? RuleFormFields.valueText(action?.value)
                  : action?.value?.toString() ?? '',
              lines: variableAction ? 1 : 3,
            ),
          if (_type == RuleActionType.clampVariable) ...[
            _fields.field(
              'min',
              s.text('最小值', 'Minimum'),
              initial: action?.minValue?.toString() ?? '',
            ),
            _fields.field(
              'max',
              s.text('最大值', 'Maximum'),
              initial: action?.maxValue?.toString() ?? '',
            ),
          ],
          if (_type == RuleActionType.emitPromptContribution) ...[
            RuleFormFields.choice(
              s.text('位置', 'Position'),
              _position,
              RulePromptPosition.values,
              (value) => setState(() => _position = value),
            ),
            if (_position == RulePromptPosition.atDepth)
              _fields.field(
                'depth',
                s.text('深度', 'Depth'),
                initial: '${action?.depth ?? 0}',
              ),
            _fields.field(
              'order',
              s.text('顺序', 'Order'),
              initial: '${action?.order ?? 100}',
            ),
            _fields.field(
              'budget',
              s.text('估算 token 预算', 'Estimated Token Budget'),
              initial: action?.tokenBudget?.toString() ?? '',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.text('仅一次', 'Once only')),
              value: _once,
              onChanged: (value) => setState(() => _once = value),
            ),
          ],
          if (_type == RuleActionType.requestGeneration) ...[
            RuleFormFields.choice(
              s.text('请求模式', 'Request Mode'),
              _mode,
              RuleGenerationMode.values,
              (value) => setState(() => _mode = value),
            ),
            RuleFormFields.choice(
              s.text('输出格式', 'Output Format'),
              _output,
              RuleGenerationOutput.values,
              (value) => setState(() => _output = value),
            ),
            if (_output == RuleGenerationOutput.jsonSchema)
              _fields.field(
                'schema',
                'JSON Schema',
                lines: 4,
                initial: action?.generationSchema == null
                    ? ''
                    : jsonEncode(action!.generationSchema),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.text('流式', 'Stream')),
              value: _stream,
              onChanged: (value) => setState(() => _stream = value),
            ),
          ],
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
        FilledButton(onPressed: _submit, child: Text(s.confirm)),
      ],
    );
  }
}
