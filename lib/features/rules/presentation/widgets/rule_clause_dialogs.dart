// 编辑规则条件和动作参数，包含提示词位置预算及生成输出意图。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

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
    try {
      final path = _fields.text('path');
      if (path.isEmpty) throw const FormatException('请输入条件字段');
      final condition = RuleCondition(
        path: path,
        operator: _operator,
        value: _operator == RuleConditionOperator.exists
            ? null
            : RuleFormFields.parseValue(_fields.text('value')),
      );
      Navigator.pop(context, condition);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('规则条件'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fields.field(
          'path',
          '字段（如 variables.hp、messageText）',
          initial: widget.condition?.path ?? '',
        ),
        RuleFormFields.choice(
          '运算符',
          _operator,
          RuleConditionOperator.values,
          (value) => setState(() => _operator = value),
        ),
        if (_operator != RuleConditionOperator.exists)
          _fields.field(
            'value',
            '比较值（支持 JSON）',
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
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('确定')),
    ],
  );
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
    try {
      final target = _fields.text('target');
      final content = _fields.rawText('value');
      final action = switch (_type) {
        RuleActionType.setVariable => RuleAction.setVariable(
          key: target,
          value: RuleFormFields.parseValue(content.trim()),
        ),
        RuleActionType.incrementVariable => RuleAction.incrementVariable(
          key: target,
          delta:
              parseRuleNumber(content) ??
              (throw const FormatException('增量必须是数字')),
        ),
        RuleActionType.clampVariable => RuleAction.clampVariable(
          key: target,
          minValue: _fields.optionalNum('min', '最小值'),
          maxValue: _fields.optionalNum('max', '最大值'),
        ),
        RuleActionType.emitPromptContribution =>
          RuleAction.emitPromptContribution(
            id: target.isEmpty
                ? 'prompt_${DateTime.now().microsecondsSinceEpoch}'
                : target,
            content: content,
            position: _position,
            depth: _fields.optionalInt('depth', '深度', nonNegative: true) ?? 0,
            order: _fields.optionalInt('order', '顺序') ?? 100,
            tokenBudget: _fields.optionalInt('budget', '预算', nonNegative: true),
            once: _once,
          ),
        RuleActionType.emitNotice => RuleAction.emitNotice(message: content),
        RuleActionType.requestGeneration => RuleAction.requestGeneration(
          prompt: content,
          mode: _mode,
          stream: _stream,
          output: _output,
          jsonSchema: _output == RuleGenerationOutput.jsonSchema
              ? _schema()
              : null,
        ),
        RuleActionType.blockSend => RuleAction.blockSend(
          reason: content.trim().isEmpty ? '已被规则阻止发送' : content.trim(),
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

  Map<String, Object?> _schema() {
    final decoded = jsonDecode(_fields.text('schema'));
    if (decoded is! Map<String, Object?> || decoded.isEmpty) {
      throw const FormatException('输出 Schema 必须是非空 JSON 对象');
    }
    return decoded;
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final variableAction =
        _type == RuleActionType.setVariable ||
        _type == RuleActionType.incrementVariable ||
        _type == RuleActionType.clampVariable;
    return AlertDialog(
      scrollable: true,
      title: const Text('规则动作'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RuleFormFields.choice(
            '动作',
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
                RuleActionType.emitPromptContribution => '片段标识',
                RuleActionType.rewriteOutput => '待替换文本（留空则整段替换）',
                RuleActionType.insertMessage => '角色（system/assistant/user）',
                _ => '变量键',
              },
              initial: action?.target ?? '',
            ),
          if (_type != RuleActionType.clampVariable)
            _fields.field(
              'value',
              switch (_type) {
                RuleActionType.setVariable => '值（支持 JSON）',
                RuleActionType.incrementVariable => '增量',
                RuleActionType.blockSend => '拦截提示',
                RuleActionType.rewriteOutput => '替换内容',
                _ => '内容',
              },
              initial: action?.type == RuleActionType.setVariable
                  ? RuleFormFields.valueText(action?.value)
                  : action?.value?.toString() ?? '',
              lines: variableAction ? 1 : 3,
            ),
          if (_type == RuleActionType.clampVariable) ...[
            _fields.field(
              'min',
              '最小值',
              initial: action?.minValue?.toString() ?? '',
            ),
            _fields.field(
              'max',
              '最大值',
              initial: action?.maxValue?.toString() ?? '',
            ),
          ],
          if (_type == RuleActionType.emitPromptContribution) ...[
            RuleFormFields.choice(
              '位置',
              _position,
              RulePromptPosition.values,
              (value) => setState(() => _position = value),
            ),
            if (_position == RulePromptPosition.atDepth)
              _fields.field('depth', '深度', initial: '${action?.depth ?? 0}'),
            _fields.field('order', '顺序', initial: '${action?.order ?? 100}'),
            _fields.field(
              'budget',
              '估算 token 预算',
              initial: action?.tokenBudget?.toString() ?? '',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('仅一次'),
              value: _once,
              onChanged: (value) => setState(() => _once = value),
            ),
          ],
          if (_type == RuleActionType.requestGeneration) ...[
            RuleFormFields.choice(
              '请求模式',
              _mode,
              RuleGenerationMode.values,
              (value) => setState(() => _mode = value),
            ),
            RuleFormFields.choice(
              '输出格式',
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
              title: const Text('流式'),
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
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}
