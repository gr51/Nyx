// 组装工坊记忆默认设置及会话的注入覆盖、条目、手动摘要与自动摘要。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/confirm_discard.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_summary_draft.dart';
import '../../domain/repositories/memory_repository.dart';
import '../../domain/services/memory_vector_indexer.dart';
import '../view_models/memory_settings_view_model.dart';
import '../widgets/context_budget_section.dart';
import '../widgets/long_term_memory_section.dart';
import '../widgets/memory_auto_summary_controls.dart';
import '../widgets/memory_auto_summary_section.dart';
import '../widgets/memory_summary_section.dart';

class MemorySettingsPage extends StatefulWidget {
  const MemorySettingsPage({
    super.key,
    this.repository,
    this.registerBackupWriter,
    this.sessionId,
    this.sessionTitle,
    this.characterId,
    this.characterName,
    this.memoryVectors,
    this.canGenerateSummary = false,
    this.onStartSummary,
    this.onConfigureModel,
    this.tablesTabBuilder,
    this.initialTab = 0,
    this.autoSummary,
  });

  final MemoryRepository? repository;
  final VoidCallback Function(BackupWriterLifecycleOwner owner)?
  registerBackupWriter;
  final String? sessionId;
  final String? sessionTitle;
  final String? characterId;
  final String? characterName;
  final MemoryVectorIndexer? memoryVectors;
  final bool canGenerateSummary;
  final StartMemorySummary? onStartSummary;
  final VoidCallback? onConfigureModel;
  final WidgetBuilder? tablesTabBuilder;
  final int initialTab;

  /// 当前会话的自动摘要控制；工坊默认页不提供。
  final MemoryAutoSummaryControls? autoSummary;

  @override
  State<MemorySettingsPage> createState() => _MemorySettingsPageState();
}

class _MemorySettingsPageState extends State<MemorySettingsPage> {
  MemorySettingsViewModel? _model;
  VoidCallback? _unregisterWriter;
  final _summaryPrompt = TextEditingController();
  bool _ltmPreview = false;
  int _shortContextTokens = 8192;
  late int _tabIndex = widget.initialTab == 1 ? 1 : 0;
  MemoryAutoSummaryControls? _autoSummary;
  int _autoSummarySerial = 0;

  String get _title {
    if (widget.sessionId == null) return '长期记忆';
    final sessionTitle = widget.sessionTitle?.trim();
    return sessionTitle == null || sessionTitle.isEmpty
        ? '长期记忆'
        : '长期记忆 · $sessionTitle';
  }

  @override
  void initState() {
    super.initState();
    _bindModel();
    _bindAutoSummary();
  }

  void _bindAutoSummary() {
    _autoSummary?.removeListener(_onAutoSummaryChanged);
    _autoSummary = widget.autoSummary;
    _autoSummarySerial = _autoSummary?.savedSerial ?? 0;
    _autoSummary?.addListener(_onAutoSummaryChanged);
  }

  /// 自动摘要写入新条目后刷新列表，使其可立即查看、编辑、删除与固定。
  void _onAutoSummaryChanged() {
    final serial = _autoSummary?.savedSerial ?? 0;
    if (serial == _autoSummarySerial) return;
    _autoSummarySerial = serial;
    unawaited(_model?.refreshEntries());
  }

  @override
  void didUpdateWidget(covariant MemorySettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository) ||
        oldWidget.registerBackupWriter != widget.registerBackupWriter ||
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.characterId != widget.characterId) {
      _bindModel();
    }
    if (!identical(oldWidget.autoSummary, widget.autoSummary)) {
      _bindAutoSummary();
    }
  }

  void _bindModel() {
    _releaseModel();
    final repository = widget.repository;
    if (repository == null) {
      _model = null;
      return;
    }
    final model = MemorySettingsViewModel(
      repository,
      sessionId: widget.sessionId,
      characterId: widget.characterId,
      memoryVectors: widget.memoryVectors,
    );
    try {
      _unregisterWriter = widget.registerBackupWriter?.call(model);
    } catch (_) {
      // 冻结期间不能暴露一个未纳入备份事务的新写入者。
      model.dispose();
      _model = null;
      rethrow;
    }
    _model = model;
    if (!model.isSession) {
      model.addListener(() {
        final prompt = model.settings.summaryPrompt;
        if (_summaryPrompt.text != prompt) _summaryPrompt.text = prompt;
      });
    }
    unawaited(model.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final model = _model;
    if (!current && model != null && model.generatingSummary) {
      model.cancelSummary(notify: false);
    }
  }

  @override
  void dispose() {
    _autoSummary?.removeListener(_onAutoSummaryChanged);
    _releaseModel();
    _summaryPrompt.dispose();
    super.dispose();
  }

  void _releaseModel() {
    final model = _model;
    final unregister = _unregisterWriter;
    _model = null;
    _unregisterWriter = null;
    if (model == null) return;
    model.dispose();
    if (unregister == null) return;
    // 页面消失不代表已接收的保存已结束；排空前仍由注册表持有此写入者。
    unawaited(model.drainForBackup().then<void>(
      (_) => unregister(),
      onError: (Object _, StackTrace _) => unregister(),
    ));
  }

  Future<void> _editEntry(
    MemorySettingsViewModel model, {
    MemoryEntry? existing,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _MemoryEntryDialog(
        initialText: existing?.content,
        model: model,
        canSubmit: () => model.canEditEntries,
        validate: (_) =>
            existing == null &&
                model.entries.length >= MemorySettingsViewModel.maxEntries
            ? '会话记忆条目数量已达上限（${MemorySettingsViewModel.maxEntries} 条）'
            : null,
        onSubmit: (content) {
          // 弹窗期间既有写入可能失败；只有新草稿被当前 owner 接收后才关闭。
          if (!mounted || !identical(model, _model) || !model.canEditEntries) {
            return false;
          }
          final next = [...model.entries];
          if (existing == null) {
            if (next.length >= MemorySettingsViewModel.maxEntries) {
              return false;
            }
            next.insert(
              0,
              MemoryEntry(
                id: 'mem-${newOpaqueId()}',
                content: content,
                createdAt: DateTime.now().toUtc(),
              ),
            );
          } else {
            final index = next.indexWhere((entry) => entry.id == existing.id);
            if (index < 0) return false;
            next[index] = next[index].copyWith(content: content);
          }
          unawaited(model.saveEntries(next));
          return true;
        },
      ),
    );
  }

  Future<void> _editCharacterEntry(
    MemorySettingsViewModel model, {
    MemoryEntry? existing,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _MemoryEntryDialog(
        title: existing == null ? '添加角色跨会话记忆' : '编辑角色跨会话记忆',
        hintText: '记录该角色在所有会话中应记住的设定、关系变化或长期承诺…',
        initialText: existing?.content,
        model: model,
        canSubmit: () => model.canEditCharacterEntries,
        validate: (_) =>
            existing == null &&
                model.characterEntries.length >=
                    MemorySettingsViewModel.maxEntries
            ? '角色跨会话记忆条目数量已达上限（${MemorySettingsViewModel.maxEntries} 条）'
            : null,
        onSubmit: (content) {
          if (!mounted ||
              !identical(model, _model) ||
              !model.canEditCharacterEntries) {
            return false;
          }
          final next = [...model.characterEntries];
          if (existing == null) {
            if (next.length >= MemorySettingsViewModel.maxEntries) {
              return false;
            }
            next.insert(
              0,
              MemoryEntry(
                id: 'cmem-${newOpaqueId()}',
                content: content,
                createdAt: DateTime.now().toUtc(),
              ),
            );
          } else {
            final index = next.indexWhere((entry) => entry.id == existing.id);
            if (index < 0) return false;
            next[index] = next[index].copyWith(content: content);
          }
          unawaited(model.saveCharacterEntries(next));
          return true;
        },
      ),
    );
  }

  Future<void> _confirmDiscardFailedSave(MemorySettingsViewModel model) async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true || !model.hasUnresolvedSave) return;
    if (await confirmDiscard(context) &&
        mounted &&
        route?.isCurrent == true &&
        identical(model, _model) &&
        !model.hasWritesInFlight) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    if (model != null) {
      return ListenableBuilder(
        listenable: model,
        builder: (context, _) => PopScope<void>(
          canPop: !model.hasWritesInFlight && !model.hasUnresolvedSave,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) {
              model.cancelSummary(notify: false);
            } else if (!model.hasWritesInFlight) {
              unawaited(_confirmDiscardFailedSave(model));
            }
          },
          child: _buildPersisted(context, model),
        ),
      );
    }
    if (widget.sessionId != null) {
      return NyxPageScaffold(
        title: _title,
        body: const Center(child: Text('会话记忆不可用')),
      );
    }
    return _buildPreview(context);
  }

  Widget _buildPreview(BuildContext context) {
    return NyxPageScaffold(
      title: _title,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          LongTermMemorySection(
            enabled: _ltmPreview,
            onChanged: (value) => setState(() => _ltmPreview = value),
          ),
          const SizedBox(height: 16),
          ContextBudgetSection(
            tokens: _shortContextTokens,
            onChanged: (value) => setState(() => _shortContextTokens = value),
          ),
          const SizedBox(height: 16),
          Text(
            '本地预览：仅改变本页显示，不启动记忆管道，不保存，也不写入本地。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPersisted(BuildContext context, MemorySettingsViewModel model) {
    final theme = Theme.of(context);
    final error = model.error;
    final startSummary = widget.onStartSummary;
    final configureModel = widget.onConfigureModel;
    final hasTablesTab = model.isSession && widget.tablesTabBuilder != null;
    final summaryBody = model.loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              if (error != null) ...[
                NyxNoticeBanner(
                  message: error,
                  actions: [
                    TextButton(
                      onPressed: model.hasPendingRetry
                          ? model.retry
                          : model.load,
                      child: Text(model.hasPendingRetry ? '重试保存' : '重新读取'),
                    ),
                  ],
                ),
                if (model.hasData) const SizedBox(height: 12),
              ],
              if (model.hasData) ...[
                if (model.showsInjectionSettings) ...[
                  if (model.isSession) _buildScope(theme, model),
                  LongTermMemorySection(
                    enabled: model.settings.longTermEnabled,
                    onChanged: model.canEditInjection
                        ? (value) => unawaited(model.saveSettings(
                              model.settings.copyWith(longTermEnabled: value),
                            ))
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _buildInjection(theme, model),
                  const SizedBox(height: 16),
                ],
                if (model.isSession) ...[
                  if (widget.autoSummary case final autoSummary?
                      when configureModel != null) ...[
                    MemoryAutoSummarySection(
                      controls: autoSummary,
                      onConfigureModel: configureModel,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (startSummary != null && configureModel != null) ...[
                    MemorySummarySection(
                      model: model,
                      start: startSummary,
                      canGenerate: widget.canGenerateSummary,
                      onConfigureModel: configureModel,
                    ),
                    const SizedBox(height: 16),
                  ],
                  _buildEntries(theme, model),
                  if (model.supportsCharacterMemory) ...[
                    const SizedBox(height: 20),
                    _buildCharacterEntries(theme, model),
                  ],
                ] else
                  _buildSummaryPrompt(theme, model),
              ],
            ],
          );
    return NyxPageScaffold(
      title: _title,
      actions: [
        if (model.isSession && (!hasTablesTab || _tabIndex == 0))
          TextButton.icon(
            key: const Key('memory-entry-add'),
            onPressed: model.canEditEntries ? () => _editEntry(model) : null,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新增条目'),
          ),
      ],
      body: hasTablesTab
          ? Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                  child: NyxSegmentedControl<int>(
                    segments: const [
                      NyxSegment<int>(
                        value: 0,
                        icon: Icons.psychology_outlined,
                        label: '摘要记忆',
                      ),
                      NyxSegment<int>(
                        value: 1,
                        icon: Icons.table_chart_outlined,
                        label: '记忆表格',
                      ),
                    ],
                    selected: _tabIndex,
                    onChanged: (value) => setState(() => _tabIndex = value),
                  ),
                ),
                Expanded(
                  child: _tabIndex == 1
                      ? widget.tablesTabBuilder!(context)
                      : summaryBody,
                ),
              ],
            )
          : summaryBody,
    );
  }

  Widget _buildScope(ThemeData theme, MemorySettingsViewModel model) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            model.hasSessionOverride ? '仅此会话' : '跟随工坊默认',
            style: theme.textTheme.labelLarge,
          ),
        ),
        if (model.hasSessionOverride)
          TextButton(
            key: const Key('memory-session-reset'),
            onPressed: model.canEditInjection ? model.resetSessionSettings : null,
            child: const Text('恢复默认'),
          ),
      ],
    ),
  );

  Widget _buildInjection(ThemeData theme, MemorySettingsViewModel model) {
    final settings = model.settings;
    final editable = model.canEditInjection;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!model.isSession) ...[
              _slider(
                theme,
                key: const Key('memory-short-term-slider'),
                title: '短期保留轮次',
                label: '${settings.shortTermLimit} 轮',
                value: settings.shortTermLimit,
                max: 100,
                divisions: 20,
                onChanged: editable
                    ? (v) => unawaited(model.saveSettings(
                          model.settings.copyWith(shortTermLimit: v.round()),
                        ))
                    : null,
              ),
              const SizedBox(height: 8),
            ],
            _slider(
              theme,
              key: const Key('memory-capacity-slider'),
              title: '长期记忆注入容量',
              label: '${settings.capacity} B',
              value: settings.capacity,
              max: 16384,
              divisions: 32,
              onChanged: editable
                  ? (v) => model.previewSettings(
                        model.settings.copyWith(capacity: v.round()),
                      )
                  : null,
              onChangeEnd: editable
                  ? (v) => unawaited(model.saveSettings(
                        model.settings.copyWith(capacity: v.round()),
                      ))
                  : null,
            ),
            const SizedBox(height: 8),
            _slider(
              theme,
              key: const Key('memory-depth-slider'),
              title: '注入深度',
              label: settings.injectionDepth == 0
                  ? '历史末尾'
                  : '倒数第 ${settings.injectionDepth} 条',
              value: settings.injectionDepth,
              max: 16,
              divisions: 16,
              onChanged: editable
                  ? (v) => model.previewSettings(
                        model.settings.copyWith(injectionDepth: v.round()),
                      )
                  : null,
              onChangeEnd: editable
                  ? (v) => unawaited(model.saveSettings(
                        model.settings.copyWith(injectionDepth: v.round()),
                      ))
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              '注入角色',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            NyxSegmentedControl<PromptRole>(
              key: const Key('memory-injection-role'),
              segments: [
                for (final role in PromptRole.values)
                  NyxSegment<PromptRole>(
                    value: role,
                    label: _roleLabel(role),
                  ),
              ],
              selected: settings.injectionRole,
              onChanged: editable
                  ? (role) => unawaited(model.saveSettings(
                        model.settings.copyWith(injectionRole: role),
                      ))
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(
    ThemeData theme, {
    required Key key,
    required String title,
    required String label,
    required int value,
    required double max,
    required int divisions,
    ValueChanged<double>? onChanged,
    ValueChanged<double>? onChangeEnd,
  }) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      Slider(
        key: key,
        value: value.clamp(0, max).toDouble(),
        max: max,
        divisions: divisions,
        label: label,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ],
  );

  String _roleLabel(PromptRole role) => switch (role) {
    PromptRole.system => 'System',
    PromptRole.user => 'User',
    PromptRole.assistant => 'Assistant',
  };

  Widget _buildSummaryPrompt(ThemeData theme, MemorySettingsViewModel model) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('摘要指令模板', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              TextField(
                key: const Key('memory-summary-prompt'),
                controller: _summaryPrompt,
                enabled: model.canEditInjection,
                maxLines: 4,
                minLines: 2,
                decoration: const InputDecoration(
                  hintText: '支持 {{conversation}} 占位符',
                ),
                onChanged: (text) => unawaited(model.saveSettings(
                      model.settings.copyWith(summaryPrompt: text),
                    )),
              ),
            ],
          ),
        ),
      );

  Widget _buildEntries(ThemeData theme, MemorySettingsViewModel model) {
    final entries = model.entries;
    final editable = model.canEditEntries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('当前会话记忆条目 (${entries.length})', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (entries.isEmpty)
          const Card(
            child: NyxEmptyNote(
              '还没有记忆条目',
              hint: '点击「新增条目」记录剧情要点',
              padding: EdgeInsets.all(20),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  InkWell(
                    onTap: editable
                        ? () => _editEntry(model, existing: entry)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AnimatedOpacity(
                            opacity: entry.enabled ? 1 : 0.55,
                            duration: NyxMotion.duration(context),
                            curve: NyxMotion.curve,
                            child: Text(
                              entry.content,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Semantics(
                                label: '启用记忆条目',
                                child: Switch(
                                  value: entry.enabled,
                                  onChanged: editable
                                      ? (enabled) {
                                          final next = [...model.entries];
                                          final entryIndex = next.indexWhere(
                                            (item) => item.id == entry.id,
                                          );
                                          if (entryIndex < 0) return;
                                          next[entryIndex] = next[entryIndex]
                                              .copyWith(enabled: enabled);
                                          unawaited(model.saveEntries(next));
                                        }
                                      : null,
                                ),
                              ),
                              const Spacer(),
                              if (model.supportsCharacterMemory)
                                IconButton(
                                  key: Key('memory-entry-promote-${entry.id}'),
                                  tooltip: '升格为角色跨会话记忆',
                                  icon: const Icon(Icons.person_pin_outlined),
                                  onPressed:
                                      editable &&
                                          model.canEditCharacterEntries &&
                                          !model.isPromotingEntry(entry.id)
                                      ? () async {
                                          final promoted = await model
                                              .promoteEntryToCharacter(
                                                entry.id,
                                              );
                                          if (promoted && mounted) {
                                            showNyxNotice(
                                              context,
                                              '已升格为角色跨会话记忆',
                                            );
                                          }
                                        }
                                      : null,
                                ),
                              IconButton(
                                key: Key('memory-entry-pin-${entry.id}'),
                                tooltip: entry.pinned ? '取消固定' : '固定条目',
                                isSelected: entry.pinned,
                                icon: const Icon(Icons.push_pin_outlined),
                                selectedIcon: const Icon(Icons.push_pin),
                                onPressed: editable
                                    ? () {
                                        final next = [...model.entries];
                                        final entryIndex = next.indexWhere(
                                          (item) => item.id == entry.id,
                                        );
                                        if (entryIndex < 0) return;
                                        next[entryIndex] = next[entryIndex]
                                            .copyWith(pinned: !entry.pinned);
                                        unawaited(model.saveEntries(next));
                                      }
                                    : null,
                              ),
                              IconButton(
                                tooltip: '删除条目',
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: theme.colorScheme.error,
                                ),
                                onPressed: editable
                                    ? () async {
                                        final confirmed = await confirmDelete(
                                          context,
                                          '这条记忆条目',
                                          message: '将永久删除这条会话记忆，此操作无法撤销。',
                                        );
                                        if (!confirmed || !mounted) return;
                                        final next = [...model.entries]
                                          ..removeWhere(
                                            (item) => item.id == entry.id,
                                          );
                                        unawaited(model.saveEntries(next));
                                      }
                                    : null,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCharacterEntries(
    ThemeData theme,
    MemorySettingsViewModel model,
  ) {
    final entries = model.characterEntries;
    final editable = model.canEditCharacterEntries;
    final name = widget.characterName?.trim();
    final scopeDescription = (name != null && name.isNotEmpty)
        ? '与「$name」的所有对话共享；删除或清空后会从本地物理移除。'
        : '该角色的所有对话共享；删除或清空后会从本地物理移除。';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '角色跨会话记忆 (${entries.length})',
              style: theme.textTheme.titleMedium,
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  key: const Key('character-memory-entry-add'),
                  onPressed: editable
                      ? () => _editCharacterEntry(model)
                      : null,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('新增'),
                ),
                if (entries.isNotEmpty)
                  TextButton.icon(
                    key: const Key('character-memory-forget-all'),
                    onPressed: editable
                        ? () async {
                            final targetName =
                                (name != null && name.isNotEmpty)
                                ? '「$name」的全部跨会话记忆'
                                : '该角色的全部跨会话记忆';
                            final confirmed = await confirmDelete(
                              context,
                              targetName,
                              message:
                                  '将从本地物理删除这些跨会话记忆文档，所有会话不再注入，此操作无法撤销。',
                            );
                            if (!confirmed ||
                                !mounted ||
                                !identical(model, _model) ||
                                !model.canEditCharacterEntries) {
                              return;
                            }
                            final ok = await model.forgetAllCharacterEntries();
                            if (ok && mounted) {
                              showNyxNotice(context, '已物理遗忘全部角色跨会话记忆');
                            }
                          }
                        : null,
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: const Text('物理遗忘'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          scopeDescription,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        if (model.characterLoadError case final loadError?)
          NyxNoticeBanner(
            message: loadError,
            actions: [
              TextButton(
                onPressed: model.reloadCharacterEntries,
                child: const Text('重新读取'),
              ),
              if (model.canResetCorruptedCharacterMemory)
                TextButton(
                  key: const Key('character-memory-reset-corrupted'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () async {
                    final targetName = (name != null && name.isNotEmpty)
                        ? '「$name」的损坏跨会话记忆文档'
                        : '损坏的角色跨会话记忆文档';
                    final confirmed = await confirmDelete(
                      context,
                      targetName,
                      message: '将物理删除无法读取的本地侧车文档并清空角色跨会话记忆，此操作无法撤销。',
                    );
                    if (!confirmed ||
                        !mounted ||
                        !identical(model, _model) ||
                        !model.canResetCorruptedCharacterMemory) {
                      return;
                    }
                    final ok = await model.forgetAllCharacterEntries();
                    if (ok && mounted) {
                      showNyxNotice(context, '已清空并重建角色跨会话记忆');
                    }
                  },
                  child: const Text('清空重建'),
                ),
            ],
          )
        else if (entries.isEmpty)
          const Card(
            child: NyxEmptyNote(
              '还没有角色跨会话记忆',
              hint: '可点击上方「新增」，或将任意会话记忆升格至此',
              padding: EdgeInsets.all(20),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  InkWell(
                    onTap: editable
                        ? () => _editCharacterEntry(model, existing: entry)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AnimatedOpacity(
                            opacity: entry.enabled ? 1 : 0.55,
                            duration: NyxMotion.duration(context),
                            curve: NyxMotion.curve,
                            child: Text(
                              entry.content,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Semantics(
                                label: '启用角色记忆条目',
                                child: Switch(
                                  value: entry.enabled,
                                  onChanged: editable
                                      ? (enabled) {
                                          final next = [
                                            ...model.characterEntries,
                                          ];
                                          final entryIndex = next.indexWhere(
                                            (item) => item.id == entry.id,
                                          );
                                          if (entryIndex < 0) return;
                                          next[entryIndex] = next[entryIndex]
                                              .copyWith(enabled: enabled);
                                          unawaited(
                                            model.saveCharacterEntries(next),
                                          );
                                        }
                                      : null,
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                key: Key('character-memory-pin-${entry.id}'),
                                tooltip: entry.pinned ? '取消固定' : '固定条目',
                                isSelected: entry.pinned,
                                icon: const Icon(Icons.push_pin_outlined),
                                selectedIcon: const Icon(Icons.push_pin),
                                onPressed: editable
                                    ? () {
                                        final next = [
                                          ...model.characterEntries,
                                        ];
                                        final entryIndex = next.indexWhere(
                                          (item) => item.id == entry.id,
                                        );
                                        if (entryIndex < 0) return;
                                        next[entryIndex] = next[entryIndex]
                                            .copyWith(pinned: !entry.pinned);
                                        unawaited(
                                          model.saveCharacterEntries(next),
                                        );
                                      }
                                    : null,
                              ),
                              IconButton(
                                tooltip: '物理遗忘条目',
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: theme.colorScheme.error,
                                ),
                                onPressed: editable
                                    ? () async {
                                        final confirmed = await confirmDelete(
                                          context,
                                          '这条角色跨会话记忆',
                                          message: '将从本地物理移除这条跨会话记忆，此操作无法撤销。',
                                        );
                                        if (!confirmed ||
                                            !mounted ||
                                            !identical(model, _model) ||
                                            !model.canEditCharacterEntries) {
                                          return;
                                        }
                                        final next = [
                                          ...model.characterEntries,
                                        ]..removeWhere(
                                          (item) => item.id == entry.id,
                                        );
                                        unawaited(
                                          model.saveCharacterEntries(next),
                                        );
                                      }
                                    : null,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _MemoryEntryDialog extends StatefulWidget {
  const _MemoryEntryDialog({
    required this.model,
    required this.onSubmit,
    required this.canSubmit,
    this.validate,
    this.title,
    this.hintText,
    this.initialText,
  });

  final MemorySettingsViewModel model;
  final bool Function(String content) onSubmit;
  final bool Function() canSubmit;
  final String? Function(String content)? validate;
  final String? title;
  final String? hintText;
  final String? initialText;

  @override
  State<_MemoryEntryDialog> createState() => _MemoryEntryDialogState();
}

class _MemoryEntryDialogState extends State<_MemoryEntryDialog> {
  late final _controller = TextEditingController(
    text: widget.initialText ?? '',
  );
  String? _validationError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final error = _validationError ?? widget.model.error;
      return AlertDialog(
        scrollable: true,
        title: Text(
          widget.title ?? (widget.initialText == null ? '添加记忆条目' : '编辑记忆条目'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('memory-entry-editor'),
              controller: _controller,
              maxLines: 5,
              minLines: 3,
              autofocus: true,
              decoration: InputDecoration(
                hintText: widget.hintText ?? '记录关键人物关系、伏笔或世界状态…',
              ),
              onChanged: (_) {
                if (_validationError != null) {
                  setState(() => _validationError = null);
                }
              },
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (widget.model.hasPendingRetry)
            TextButton(
              onPressed: widget.model.hasWritesInFlight
                  ? null
                  : () => unawaited(widget.model.retry()),
              child: const Text('重试保存'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('memory-entry-save'),
            onPressed: widget.canSubmit()
                ? () {
                    final content = _controller.text.trim();
                    final issue =
                        MemorySettingsViewModel.validateEntryContent(content) ??
                        widget.validate?.call(content);
                    if (issue != null) {
                      setState(() => _validationError = issue);
                      return;
                    }
                    if (!widget.onSubmit(content)) return;
                    Navigator.pop(context);
                  }
                : null,
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
}
