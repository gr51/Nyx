// 展示并管理当前会话的规则变量模式、内置模板、规则 DSL 和静态导入草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/models/variable_schema.dart';
import '../../domain/repositories/rule_repository.dart';
import '../../domain/services/rule_preset_templates.dart';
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
  var _applyingTemplate = false;

  bool get _canEdit => _viewModel.canEdit && !_applyingTemplate;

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
    if (!_canEdit) return;
    final field = await showDialog<VariableFieldSchema>(
      context: context,
      builder: (_) => VariableFieldDialog(
        existingKeys: _viewModel.schemaFields.map((field) => field.key).toSet(),
      ),
    );
    if (field != null && mounted && _canEdit) {
      await _viewModel.addSchemaField(field);
    }
  }

  Future<void> _editField(VariableFieldSchema field) async {
    if (!_canEdit) return;
    final next = await showDialog<VariableFieldSchema>(
      context: context,
      builder: (_) => VariableFieldDialog(field: field),
    );
    if (next != null && mounted && _canEdit) {
      await _viewModel.addSchemaField(next);
    }
  }

  Future<void> _editRule([RuleDefinition? rule]) async {
    if (!_canEdit) return;
    final next = await showDialog<RuleDefinition>(
      context: context,
      builder: (_) => RuleDefinitionDialog(
        rule: rule,
        existingIds: _viewModel.rules.map((item) => item.id).toSet(),
      ),
    );
    if (next == null || !mounted || !_canEdit) return;
    if (rule == null) {
      await _viewModel.addRule(next);
    } else {
      await _viewModel.updateRule(next);
    }
  }

  Future<void> _import() async {
    if (!_canEdit) return;
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _RuleStaticImportDialog(),
    );
    if (raw == null || !mounted || !_canEdit) return;
    final preview = _viewModel.detectDraft(raw);
    if (!mounted) return;
    final apply = await showRuleImportPreviewDialog(context, preview);
    if (apply && mounted && _canEdit) await _viewModel.applyImportPreview();
  }

  Future<void> _selectTemplate() async {
    if (!_canEdit) return;
    final template = await showDialog<RulePresetTemplate>(
      context: context,
      builder: (_) => const _RuleTemplateDialog(),
    );
    if (template == null || !mounted || !_canEdit) return;
    setState(() => _applyingTemplate = true);
    try {
      // 复用会话保存入口；失败即停止，再次选择时跳过已成功加入的项。
      for (final field in template.pack.variableSchema.fields) {
        if (!mounted || !_viewModel.canEdit) return;
        if (_viewModel.pack.variableSchema.fieldByKey(field.key) != null) {
          continue;
        }
        if (!await _viewModel.addSchemaField(field)) return;
      }
      for (final rule in template.pack.rules) {
        if (!mounted || !_viewModel.canEdit) return;
        if (_viewModel.rules.any((existing) => existing.id == rule.id)) {
          continue;
        }
        if (!await _viewModel.addRule(rule)) return;
      }
    } finally {
      if (mounted) setState(() => _applyingTemplate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) => NyxPageScaffold(
        title: s.text('原生规则与变量', 'Native Rules & Variables'),
        actions: [
          IconButton(
            key: const Key('rules_template_button'),
            tooltip: s.text('模板', 'Templates'),
            onPressed: _canEdit ? _selectTemplate : null,
            icon: const Icon(Icons.auto_awesome_outlined),
          ),
          IconButton(
            key: const Key('rules_import_button'),
            tooltip: s.text('静态导入草稿', 'Static Import Draft'),
            onPressed: _canEdit ? _import : null,
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final result = _viewModel.dryRunResult;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (_viewModel.error case final error?) ...[
          NyxNoticeBanner(
            message: error,
            actions: [
              if (widget.repository != null)
                TextButton(
                  onPressed: _viewModel.busy || _applyingTemplate
                      ? null
                      : _viewModel.load,
                  child: Text(s.text('重新加载', 'Reload')),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: Text(
                s.text('变量模式', 'Variable Schema'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const Key('rules_add_field_button'),
              tooltip: s.text('新增变量', 'Add Variable'),
              onPressed: _canEdit ? _addField : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (_viewModel.schemaFields.isEmpty)
          Card(
            child: NyxEmptyNote(
              s.text('暂无变量字段', 'No variable fields yet'),
              hint: s.text('点击右上角 + 添加变量字段', 'Tap + in the top right to add a variable field'),
              padding: const EdgeInsets.all(20),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, field) in _viewModel.schemaFields.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    key: Key('rule_field_tile_${field.key}'),
                    contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    title: Text(
                      '${field.label} (${field.key})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        field.type.name,
                        if (field.defaultValue != null)
                          s.text('默认 ${field.defaultValue}', 'Default ${field.defaultValue}'),
                        if (field.minValue != null || field.maxValue != null)
                          s.text(
                            '范围 ${field.minValue ?? '−∞'} 至 ${field.maxValue ?? '+∞'}',
                            'Range ${field.minValue ?? '−∞'} to ${field.maxValue ?? '+∞'}',
                          ),
                        if (field.isDerived)
                          s.text('派生 ${field.derivedExpression}', 'Derived ${field.derivedExpression}'),
                        if (field.readOnly) s.text('只读', 'Read-only'),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _canEdit ? () => _editField(field) : null,
                    trailing: IconButton(
                      key: Key('rule_field_delete_${field.key}'),
                      tooltip: s.text('删除变量', 'Delete Variable'),
                      icon: Icon(
                        Icons.delete_outline,
                        color: theme.colorScheme.error,
                      ),
                      onPressed: _canEdit
                          ? () => _viewModel.deleteSchemaField(field.key)
                          : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Text(
                s.text('规则列表', 'Rules'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const Key('rules_add_button'),
              tooltip: s.text('新增规则', 'Add Rule'),
              onPressed: _canEdit ? () => _editRule() : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (_viewModel.rules.isEmpty)
          Card(
            child: NyxEmptyNote(
              s.text('暂无规则', 'No rules yet'),
              hint: s.text('点击右上角 + 添加规则，或从页头套用模板', 'Tap + to add a rule, or apply a template from the header'),
              padding: const EdgeInsets.all(20),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, rule) in _viewModel.rules.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    key: Key('rule_tile_${rule.id}'),
                    contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    title: Text(
                      rule.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      s.text(
                        '${_eventName(rule.trigger, s)} · ${rule.conditions.length} 条件 · ${rule.actions.length} 动作 · ${rule.priority}',
                        '${_eventName(rule.trigger, s)} · ${rule.conditions.length} cond · ${rule.actions.length} act · ${rule.priority}',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _canEdit ? () => _editRule(rule) : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          key: Key('rule_switch_${rule.id}'),
                          value: rule.enabled,
                          onChanged: _canEdit
                              ? (value) => _viewModel.toggleRule(rule.id, value)
                              : null,
                        ),
                        IconButton(
                          tooltip: s.text('删除规则', 'Delete Rule'),
                          icon: Icon(
                            Icons.delete_outline,
                            color: theme.colorScheme.error,
                          ),
                          onPressed: _canEdit
                              ? () => _viewModel.deleteRule(rule.id)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 18),
        Text(s.text('空跑', 'Dry Run'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RuleFormFields.choice(
                  s.text('触发事件', 'Trigger Event'),
                  _dryRunEvent,
                  RuleTriggerEvent.values,
                  (value) => setState(() => _dryRunEvent = value),
                  itemLabel: (event) => _eventName(event, s),
                ),
                TextField(
                  key: const Key('rules_dry_run_input'),
                  controller: _dryRunController,
                  decoration: InputDecoration(
                    labelText: s.text('测试消息', 'Test Message'),
                    border:
                        theme.inputDecorationTheme.border ??
                        const OutlineInputBorder(),
                  ),
                  minLines: 1,
                  maxLines: 3,
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    key: const Key('rules_dry_run_button'),
                    onPressed: _applyingTemplate
                        ? null
                        : () => _viewModel.runDryTest(
                            event: _dryRunEvent,
                            messageText: _dryRunController.text,
                          ),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(s.text('空跑', 'Dry Run')),
                  ),
                ),
                if (result != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          s.text(
                            '命中：${result.matchedRuleIds.isEmpty ? '无' : result.matchedRuleIds.join('、')}',
                            'Matched: ${result.matchedRuleIds.isEmpty ? 'None' : result.matchedRuleIds.join(', ')}',
                          ),
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          s.text('变量：${result.variables}', 'Variables: ${result.variables}'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        for (final contribution in result.promptContributions)
                          Text(
                            s.text(
                              '提示词 ${contribution.position.name} · 深度 ${contribution.depth} · 顺序 ${contribution.order}：${contribution.content}',
                              'Prompt ${contribution.position.name} · Depth ${contribution.depth} · Order ${contribution.order}: ${contribution.content}',
                            ),
                          ),
                        for (final notice in result.notices)
                          Text(s.text('提醒：$notice', 'Notice: $notice')),
                        for (final request in result.generationRequests)
                          Text(
                            s.text(
                              '生成意图 ${request.mode.name} · ${request.output.name}${request.stream ? ' · 流式' : ''}',
                              'Generation ${request.mode.name} · ${request.output.name}${request.stream ? ' · Stream' : ''}',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _eventName(RuleTriggerEvent event, NyxStrings s) => switch (event) {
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
  };
}

class _RuleTemplateDialog extends StatelessWidget {
  const _RuleTemplateDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    return AlertDialog(
      key: const Key('rules_template_dialog'),
      scrollable: true,
      title: Text(s.text('选择模板', 'Select Template')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.text(
                '加入当前会话，保留已有同名变量和相同标识的规则。',
                'Adds to current session while preserving existing variables and rules with the same ID.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (final template in RulePresetTemplates.all)
              ListTile(
                key: Key('rules_template_${template.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(template.name),
                subtitle: Text(template.description),
                trailing: const Icon(Icons.add),
                onTap: () => Navigator.pop(context, template),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
      ],
    );
  }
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(s.text('静态导入', 'Static Import')),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fields.field(
              'source',
              s.text('JSON、YAML initvar、世界书或插件元数据', 'JSON, YAML initvar, Worldbook, or plugin metadata'),
              lines: 8,
            ),
            Text(
              s.text('仅解析变量与停用规则，不执行外部脚本。', 'Only parses variables and disabled rules; external scripts are not executed.'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const Key('rules_import_detect_btn'),
          onPressed: () => Navigator.pop(context, _fields.rawText('source')),
          child: Text(s.text('识别', 'Detect')),
        ),
      ],
    );
  }
}
