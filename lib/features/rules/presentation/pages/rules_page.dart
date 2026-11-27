// 展示并管理当前会话的规则变量模式、规则 DSL 和静态导入草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/models/variable_schema.dart';
import '../../domain/repositories/rule_repository.dart';
import '../view_models/rules_view_model.dart';
import '../widgets/rule_definition_dialog.dart';
import '../widgets/rule_form_fields.dart';
import '../widgets/rule_import_preview_dialog.dart';
import '../widgets/variable_field_dialog.dart';

class RulesPage extends StatefulWidget {
  const RulesPage({
    super.key,
    required this.sessionId,
    this.repository,
    this.initialPack,
  });

  final String sessionId;
  final RuleRepository? repository;
  final RulePack? initialPack;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  late final RulesViewModel _viewModel;
  final _dryRunController = TextEditingController();
  var _dryRunEvent = RuleTriggerEvent.beforeSend;

  @override
  void initState() {
    super.initState();
    _viewModel = RulesViewModel(
      sessionId: widget.sessionId,
      repository: widget.repository,
      initialPack: widget.initialPack,
    )..load();
  }

  @override
  void dispose() {
    _dryRunController.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  Future<void> _addField() async {
    final field = await showDialog<VariableFieldSchema>(
      context: context,
      builder: (_) => VariableFieldDialog(
        existingKeys: _viewModel.schemaFields.map((field) => field.key).toSet(),
      ),
    );
    if (field != null && mounted) await _viewModel.addSchemaField(field);
  }

  Future<void> _editField(VariableFieldSchema field) async {
    final next = await showDialog<VariableFieldSchema>(
      context: context,
      builder: (_) => VariableFieldDialog(field: field),
    );
    if (next != null && mounted) await _viewModel.addSchemaField(next);
  }

  Future<void> _editRule([RuleDefinition? rule]) async {
    final next = await showDialog<RuleDefinition>(
      context: context,
      builder: (_) => RuleDefinitionDialog(
        rule: rule,
        existingIds: _viewModel.rules.map((item) => item.id).toSet(),
      ),
    );
    if (next == null || !mounted) return;
    if (rule == null) {
      await _viewModel.addRule(next);
    } else {
      await _viewModel.updateRule(next);
    }
  }

  Future<void> _import() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _RuleStaticImportDialog(),
    );
    if (raw == null || !mounted) return;
    final preview = _viewModel.detectDraft(raw);
    if (!mounted) return;
    final apply = await showRuleImportPreviewDialog(context, preview);
    if (apply && mounted) await _viewModel.applyImportPreview();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _viewModel,
    builder: (context, _) => NyxPageScaffold(
      title: '原生规则与变量',
      actions: [
        IconButton(
          key: const Key('rules_import_button'),
          tooltip: '静态导入草稿',
          onPressed: _viewModel.canEdit ? _import : null,
          icon: const Icon(Icons.file_upload_outlined),
        ),
        IconButton(
          key: const Key('rules_add_field_button'),
          tooltip: '新增变量',
          onPressed: _viewModel.canEdit ? _addField : null,
          icon: const Icon(Icons.data_object),
        ),
        IconButton(
          key: const Key('rules_add_button'),
          tooltip: '新增规则',
          onPressed: _viewModel.canEdit ? () => _editRule() : null,
          icon: const Icon(Icons.add),
        ),
      ],
      body: _buildBody(context),
    ),
  );

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final result = _viewModel.dryRunResult;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (_viewModel.error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
                if (widget.repository != null)
                  TextButton(
                    onPressed: _viewModel.busy ? null : _viewModel.load,
                    child: const Text('重新加载'),
                  ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(child: Text('变量模式', style: theme.textTheme.titleMedium)),
            IconButton(
              tooltip: '新增变量',
              onPressed: _viewModel.canEdit ? _addField : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (_viewModel.schemaFields.isEmpty)
          const ListTile(title: Text('暂无变量字段'))
        else
          for (final field in _viewModel.schemaFields)
            ListTile(
              title: Text('${field.label} (${field.key})'),
              subtitle: Text(
                [
                  field.type.name,
                  if (field.defaultValue != null) '默认 ${field.defaultValue}',
                  if (field.minValue != null || field.maxValue != null)
                    '范围 ${field.minValue ?? '−∞'} 至 ${field.maxValue ?? '+∞'}',
                  if (field.isDerived) '派生 ${field.derivedExpression}',
                  if (field.readOnly) '只读',
                ].join(' · '),
              ),
              onTap: _viewModel.canEdit ? () => _editField(field) : null,
            ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(child: Text('规则列表', style: theme.textTheme.titleMedium)),
            IconButton(
              tooltip: '新增规则',
              onPressed: _viewModel.canEdit ? () => _editRule() : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (_viewModel.rules.isEmpty)
          const ListTile(title: Text('暂无规则'))
        else
          for (final rule in _viewModel.rules)
            ListTile(
              key: Key('rule_tile_${rule.id}'),
              title: Text(rule.name),
              subtitle: Text(
                '${_eventName(rule.trigger)} · ${rule.conditions.length} 条件 · ${rule.actions.length} 动作 · ${rule.priority}',
              ),
              onTap: _viewModel.canEdit ? () => _editRule(rule) : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    key: Key('rule_switch_${rule.id}'),
                    value: rule.enabled,
                    onChanged: _viewModel.canEdit
                        ? (value) => _viewModel.toggleRule(rule.id, value)
                        : null,
                  ),
                  IconButton(
                    tooltip: '删除规则',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _viewModel.canEdit
                        ? () => _viewModel.deleteRule(rule.id)
                        : null,
                  ),
                ],
              ),
            ),
        const SizedBox(height: 18),
        Text('空跑', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        RuleFormFields.choice(
          '触发事件',
          _dryRunEvent,
          RuleTriggerEvent.values,
          (value) => setState(() => _dryRunEvent = value),
          itemLabel: _eventName,
        ),
        TextField(
          key: const Key('rules_dry_run_input'),
          controller: _dryRunController,
          decoration: const InputDecoration(
            labelText: '测试消息',
            border: OutlineInputBorder(),
          ),
          minLines: 1,
          maxLines: 3,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const Key('rules_dry_run_button'),
            onPressed: () => _viewModel.runDryTest(
              event: _dryRunEvent,
              messageText: _dryRunController.text,
            ),
            icon: const Icon(Icons.play_arrow),
            label: const Text('空跑'),
          ),
        ),
        if (result != null) ...[
          const Divider(),
          Text(
            '命中：${result.matchedRuleIds.join('、')}',
            style: theme.textTheme.bodyMedium,
          ),
          Text('变量：${result.variables}'),
          for (final contribution in result.promptContributions)
            Text(
              '提示词 ${contribution.position.name} · 深度 ${contribution.depth} · 顺序 ${contribution.order}：${contribution.content}',
            ),
          for (final notice in result.notices) Text('提醒：$notice'),
          for (final request in result.generationRequests)
            Text(
              '生成意图 ${request.mode.name} · ${request.output.name}${request.stream ? ' · 流式' : ''}',
            ),
        ],
      ],
    );
  }

  static String _eventName(RuleTriggerEvent event) => switch (event) {
    RuleTriggerEvent.beforeSend => 'beforeSend · 发送前',
    RuleTriggerEvent.afterReply => 'afterReply · 回复后',
    RuleTriggerEvent.messageEdited => 'messageEdited · 消息编辑',
    RuleTriggerEvent.messageDeleted => 'messageDeleted · 消息删除',
    RuleTriggerEvent.swipeChanged => 'swipeChanged · Swipe 切换',
    RuleTriggerEvent.variableChanged => 'variableChanged · 变量变化',
  };
}

class _RuleStaticImportDialog extends StatefulWidget {
  const _RuleStaticImportDialog();

  @override
  State<_RuleStaticImportDialog> createState() =>
      _RuleStaticImportDialogState();
}

class _RuleStaticImportDialogState extends State<_RuleStaticImportDialog> {
  final _fields = RuleFormFields();

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('静态导入'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _fields.field('source', 'JSON、YAML initvar、世界书或酒馆元数据', lines: 8),
          const Text('外部脚本不会运行。导入内容只生成待检查的变量和停用规则。'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('rules_import_detect_btn'),
        onPressed: () => Navigator.pop(context, _fields.rawText('source')),
        child: const Text('识别'),
      ),
    ],
  );
}
