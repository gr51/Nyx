// 提供触发事件、规则条件和规则动作的完整 DSL 编辑对话框。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/models/variable_schema.dart';
import 'rule_clause_dialogs.dart';
import 'rule_form_fields.dart';

class RuleDefinitionDialog extends StatefulWidget {
  const RuleDefinitionDialog({
    super.key,
    this.rule,
    this.existingIds = const {},
  });

  final RuleDefinition? rule;
  final Set<String> existingIds;

  @override
  State<RuleDefinitionDialog> createState() => _RuleDefinitionDialogState();
}

class _RuleDefinitionDialogState extends State<RuleDefinitionDialog> {
  final _fields = RuleFormFields();
  late var _trigger = widget.rule?.trigger ?? RuleTriggerEvent.beforeSend;
  late var _enabled = widget.rule?.enabled ?? true;
  late var _conditions = [...?widget.rule?.conditions];
  late var _actions = [...?widget.rule?.actions];
  String? _error;

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  Future<void> _editCondition([int? index]) async {
    final result = await showDialog<RuleCondition>(
      context: context,
      builder: (_) => RuleConditionDialog(
        condition: index == null ? null : _conditions[index],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (index == null) {
        _conditions = [..._conditions, result];
      } else {
        _conditions[index] = result;
      }
    });
  }

  Future<void> _editAction([int? index]) async {
    final result = await showDialog<RuleAction>(
      context: context,
      builder: (_) =>
          RuleActionDialog(action: index == null ? null : _actions[index]),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (index == null) {
        _actions = [..._actions, result];
      } else {
        _actions[index] = result;
      }
    });
  }

  void _submit() {
    final s = NyxStrings.of(context);
    try {
      final name = _fields.text('name');
      if (name.isEmpty) {
        throw FormatException(s.text('请输入规则名称', 'Please enter a rule name'));
      }
      final old = widget.rule;
      final id = old?.id ?? _fields.text('id');
      if (id.isEmpty || (old == null && widget.existingIds.contains(id))) {
        throw FormatException(
          s.text('规则标识为空或已存在', 'Rule ID is empty or already exists'),
        );
      }
      final priority = int.tryParse(_fields.text('priority')) ?? 100;
      final rule = RuleDefinition(
        id: id,
        name: name,
        enabled: _enabled,
        priority: priority,
        trigger: _trigger,
        conditions: List.unmodifiable(_conditions),
        actions: List.unmodifiable(_actions),
      );
      RulePack(
        id: 'validate',
        name: 'validate',
        variableSchema: const VariableSchemaSet(id: 'validate'),
        rules: [rule],
      ).validate();
      Navigator.pop(context, rule);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final old = widget.rule;
    final s = NyxStrings.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(
        old == null
            ? s.text('新增规则', 'Add Rule')
            : s.text('编辑规则', 'Edit Rule'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (old == null) _fields.field('id', s.text('规则标识', 'Rule ID')),
          _fields.field(
            'name',
            s.text('规则名称', 'Rule Name'),
            initial: old?.name ?? '',
          ),
          _fields.field(
            'priority',
            s.text('优先级（数字越小越早执行）', 'Priority (lower runs earlier)'),
            initial: '${old?.priority ?? 100}',
          ),
          RuleFormFields.choice(
            s.text('触发事件', 'Trigger Event'),
            _trigger,
            RuleTriggerEvent.values,
            (value) => setState(() => _trigger = value),
                itemLabel: (event) => switch (event) {
                  RuleTriggerEvent.beforeSend =>
                    s.text('beforeSend · 发送前', 'beforeSend · Before Send'),
                  RuleTriggerEvent.afterReply =>
                    s.text('afterReply · 回复后', 'afterReply · After Reply'),
                  RuleTriggerEvent.messageEdited =>
                    s.text('messageEdited · 消息编辑', 'messageEdited · Message Edited'),
                  RuleTriggerEvent.messageDeleted =>
                    s.text('messageDeleted · 消息删除', 'messageDeleted · Message Deleted'),
                  RuleTriggerEvent.swipeChanged =>
                    s.text('swipeChanged · Swipe 切换', 'swipeChanged · Swipe Changed'),
                  RuleTriggerEvent.variableChanged =>
                    s.text('variableChanged · 变量变化', 'variableChanged · Variable Changed'),
                },
              ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.text('启用', 'Enabled')),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          const Divider(),
          Row(
            children: [
              Expanded(child: Text(s.text('全部条件均满足', 'All conditions must match'))),
              IconButton(
                tooltip: s.text('添加条件', 'Add Condition'),
                onPressed: () => _editCondition(),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          for (var index = 0; index < _conditions.length; index++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${_conditions[index].path} ${_conditions[index].operator.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _editCondition(index),
              trailing: IconButton(
                tooltip: s.text('删除条件', 'Delete Condition'),
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _conditions.removeAt(index)),
              ),
            ),
          const Divider(),
          Row(
            children: [
              Expanded(child: Text(s.text('依序执行动作', 'Actions run in order'))),
              IconButton(
                tooltip: s.text('添加动作', 'Add Action'),
                onPressed: () => _editAction(),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          for (var index = 0; index < _actions.length; index++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _actions[index].type.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _actions[index].target ??
                    _actions[index].value?.toString() ??
                    '',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _editAction(index),
              trailing: IconButton(
                tooltip: s.text('删除动作', 'Delete Action'),
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _actions.removeAt(index)),
              ),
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
