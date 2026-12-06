// 展示并管理当前会话的规则变量模式、内置模板、规则 DSL 和静态导入草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _viewModel,
    builder: (context, _) => NyxPageScaffold(
      title: '原生规则与变量',
      actions: [
        IconButton(
          key: const Key('rules_template_button'),
          tooltip: '模板',
          onPressed: _canEdit ? _selectTemplate : null,
          icon: const Icon(Icons.auto_awesome_outlined),
        ),
        IconButton(
          key: const Key('rules_import_button'),
          tooltip: '静态导入草稿',
          onPressed: _canEdit ? _import : null,
          icon: const Icon(Icons.file_upload_outlined),
        ),
      ],
      body: _buildBody(context),
    ),
  );

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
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
                  child: const Text('重新加载'),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(child: Text('变量模式', style: theme.textTheme.titleMedium)),
            IconButton(
              key: const Key('rules_add_field_button'),
              tooltip: '新增变量',
              onPressed: _canEdit ? _addField : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (_viewModel.schemaFields.isEmpty)
          const Card(
            child: NyxEmptyNote(
              '暂无变量字段',
              hint: '点击右上角 + 添加变量字段',
              padding: EdgeInsets.all(20),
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
                          '默认 ${field.defaultValue}',
                        if (field.minValue != null || field.maxValue != null)
                          '范围 ${field.minValue ?? '−∞'} 至 ${field.maxValue ?? '+∞'}',
                        if (field.isDerived) '派生 ${field.derivedExpression}',
                        if (field.readOnly) '只读',
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _canEdit ? () => _editField(field) : null,
                    trailing: IconButton(
                      key: Key('rule_field_delete_${field.key}'),
                      tooltip: '删除变量',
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
            Expanded(child: Text('规则列表', style: theme.textTheme.titleMedium)),
            IconButton(
              key: const Key('rules_add_button'),
              tooltip: '新增规则',
              onPressed: _canEdit ? () => _editRule() : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (_viewModel.rules.isEmpty)
          const Card(
            child: NyxEmptyNote(
              '暂无规则',
              hint: '点击右上角 + 添加规则，或从页头套用模板',
              padding: EdgeInsets.all(20),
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
                      '${_eventName(rule.trigger)} · ${rule.conditions.length} 条件 · ${rule.actions.length} 动作 · ${rule.priority}',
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
                          tooltip: '删除规则',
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
        Text('空跑', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                  decoration: InputDecoration(
                    labelText: '测试消息',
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
                    label: const Text('空跑'),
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
                          '命中：${result.matchedRuleIds.isEmpty ? '无' : result.matchedRuleIds.join('、')}',
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          '变量：${result.variables}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        for (final contribution in result.promptContributions)
                          Text(
                            '提示词 ${contribution.position.name} · 深度 ${contribution.depth} · 顺序 ${contribution.order}：${contribution.content}',
                          ),
                        for (final notice in result.notices)
                          Text('提醒：$notice'),
                        for (final request in result.generationRequests)
                          Text(
                            '生成意图 ${request.mode.name} · ${request.output.name}${request.stream ? ' · 流式' : ''}',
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

  static String _eventName(RuleTriggerEvent event) => switch (event) {
    RuleTriggerEvent.beforeSend => 'beforeSend · 发送前',
    RuleTriggerEvent.afterReply => 'afterReply · 回复后',
    RuleTriggerEvent.messageEdited => 'messageEdited · 消息编辑',
    RuleTriggerEvent.messageDeleted => 'messageDeleted · 消息删除',
    RuleTriggerEvent.swipeChanged => 'swipeChanged · Swipe 切换',
    RuleTriggerEvent.variableChanged => 'variableChanged · 变量变化',
  };
}

class _RuleTemplateDialog extends StatelessWidget {
  const _RuleTemplateDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('rules_template_dialog'),
      scrollable: true,
      title: const Text('选择模板'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '加入当前会话，保留已有同名变量和相同标识的规则。',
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
          child: const Text('取消'),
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
    return AlertDialog(
      scrollable: true,
      title: const Text('静态导入'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fields.field('source', 'JSON、YAML initvar、世界书或酒馆元数据', lines: 8),
            Text(
              '仅解析变量与停用规则，不执行外部脚本。',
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
}
