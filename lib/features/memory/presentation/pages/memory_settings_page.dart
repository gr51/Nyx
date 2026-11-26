// 管理长期记忆全局策略与会话记忆条目的读取、编辑和原子持久化。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/widgets/context_budget_section.dart';
import 'package:nyx/features/memory/presentation/widgets/long_term_memory_section.dart';

/// When [repository] is omitted, keeps the original local preview mode for
/// backwards compatibility with isolated widget tests. When [repository] is
/// provided, persists global [MemorySettings] and optional per-session
/// [MemoryEntry] records atomically.
class MemorySettingsPage extends StatefulWidget {
  const MemorySettingsPage({
    super.key,
    this.repository,
    this.sessionId,
    this.sessionTitle,
  });

  final MemoryRepository? repository;
  final String? sessionId;
  final String? sessionTitle;

  @override
  State<MemorySettingsPage> createState() => _MemorySettingsPageState();
}

class _MemorySettingsPageState extends State<MemorySettingsPage> {
  // Legacy preview state (when repository == null)
  bool _ltmPreview = false;
  int _shortContextTokens = 8192;

  // Real persisted state (when repository != null)
  bool _loading = false;
  String? _error;
  MemorySettings _settings = const MemorySettings();
  List<MemoryEntry> _entries = const [];
  final _summaryPrompt = TextEditingController();
  bool _syncingPrompt = false;

  @override
  void initState() {
    super.initState();
    _summaryPrompt.text = _settings.summaryPrompt;
    if (widget.repository != null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _summaryPrompt.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = widget.repository;
    if (repo == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = await repo.loadSettings();
      final entries = widget.sessionId == null
          ? const <MemoryEntry>[]
          : await repo.loadEntries(widget.sessionId!);
      if (!mounted) return;
      _syncingPrompt = true;
      _summaryPrompt.text = loaded.summaryPrompt;
      _syncingPrompt = false;
      setState(() {
        _settings = loaded;
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取记忆设置失败，请重试。';
      });
    }
  }

  Future<void> _saveSettings(MemorySettings next) async {
    final repo = widget.repository;
    if (repo == null) return;
    setState(() {
      _settings = next;
      _error = null;
    });
    try {
      await repo.saveSettings(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '保存记忆设置失败，请重试。');
    }
  }

  Future<void> _saveEntries(List<MemoryEntry> next) async {
    final repo = widget.repository;
    final sessionId = widget.sessionId;
    if (repo == null || sessionId == null) return;
    setState(() {
      _entries = List.unmodifiable(next);
      _error = null;
    });
    try {
      await repo.saveEntries(sessionId, next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '保存会话记忆条目失败，请重试。');
    }
  }

  Future<void> _editEntry({MemoryEntry? existing}) async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => _MemoryEntryDialog(initialText: existing?.content),
    );
    if (result == null || result.isEmpty || !mounted) return;
    final next = [..._entries];
    if (existing == null) {
      next.insert(
        0,
        MemoryEntry(
          id: 'mem-${newOpaqueId()}',
          content: result,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    } else {
      final idx = next.indexWhere((e) => e.id == existing.id);
      if (idx >= 0) {
        next[idx] = existing.copyWith(content: result);
      }
    }
    await _saveEntries(next);
  }

  String _roleLabel(PromptRole role) => switch (role) {
    PromptRole.system => 'System',
    PromptRole.user => 'User',
    PromptRole.assistant => 'Assistant',
  };

  @override
  Widget build(BuildContext context) {
    if (widget.repository == null) {
      return _buildPreview(context);
    }
    return _buildPersisted(context);
  }

  Widget _buildPreview(BuildContext context) {
    return NyxPageScaffold(
      title: '长期记忆',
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

  Widget _buildPersisted(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = widget.sessionId == null
        ? '长期记忆'
        : (widget.sessionTitle?.trim().isNotEmpty == true
              ? '会话记忆 · ${widget.sessionTitle}'
              : '会话记忆');
    return NyxPageScaffold(
      title: title,
      actions: [
        if (widget.sessionId != null)
          TextButton.icon(
            key: const Key('memory-entry-add'),
            onPressed: _loading ? null : () => _editEntry(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新增条目'),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (_error != null) ...[
                  Card(
                    color: colors.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _error!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onErrorContainer,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _load,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                LongTermMemorySection(
                  enabled: _settings.longTermEnabled,
                  onChanged: (value) => unawaited(
                    _saveSettings(_settings.copyWith(longTermEnabled: value)),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '短期保留轮次',
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            Text(
                              '${_settings.shortTermLimit} 轮',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          key: const Key('memory-short-term-slider'),
                          value: _settings.shortTermLimit.toDouble().clamp(
                            0,
                            100,
                          ),
                          min: 0,
                          max: 100,
                          divisions: 20,
                          label: '${_settings.shortTermLimit} 轮',
                          onChanged: (v) => unawaited(
                            _saveSettings(
                              _settings.copyWith(shortTermLimit: v.round()),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '长期记忆注入容量',
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            Text(
                              '${_settings.capacity} B',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          key: const Key('memory-capacity-slider'),
                          value: _settings.capacity.toDouble().clamp(
                            512,
                            16384,
                          ),
                          min: 512,
                          max: 16384,
                          divisions: 31,
                          label: '${_settings.capacity} B',
                          onChanged: (v) => unawaited(
                            _saveSettings(
                              _settings.copyWith(capacity: v.round()),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '注入深度',
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            Text(
                              '倒数第 ${_settings.injectionDepth} 条',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          key: const Key('memory-depth-slider'),
                          value: _settings.injectionDepth.toDouble().clamp(
                            0,
                            16,
                          ),
                          min: 0,
                          max: 16,
                          divisions: 16,
                          label: '${_settings.injectionDepth}',
                          onChanged: (v) => unawaited(
                            _saveSettings(
                              _settings.copyWith(injectionDepth: v.round()),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '注入角色',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<PromptRole>(
                          key: const Key('memory-injection-role'),
                          showSelectedIcon: false,
                          segments: [
                            for (final role in PromptRole.values)
                              ButtonSegment<PromptRole>(
                                value: role,
                                label: Text(_roleLabel(role)),
                              ),
                          ],
                          selected: {_settings.injectionRole},
                          onSelectionChanged: (selection) => unawaited(
                            _saveSettings(
                              _settings.copyWith(
                                injectionRole: selection.first,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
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
                          maxLines: 4,
                          minLines: 2,
                          decoration: const InputDecoration(
                            hintText: '支持 {{conversation}} 占位符',
                          ),
                          onChanged: (text) {
                            if (_syncingPrompt) return;
                            unawaited(
                              _saveSettings(
                                _settings.copyWith(summaryPrompt: text),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.sessionId != null) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '当前会话记忆条目 (${_entries.length})',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_entries.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          '暂无记忆条目。点击右上角“新增条目”记录本场剧情的重要事实，将在启用长期记忆后按设定深度注入。',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final (index, entry) in _entries.indexed) ...[
                            if (index > 0) const Divider(height: 1),
                            ListTile(
                              title: Text(
                                entry.content,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              leading: Switch(
                                value: entry.enabled,
                                onChanged: (enabled) {
                                  final next = [..._entries];
                                  next[index] = entry.copyWith(
                                    enabled: enabled,
                                  );
                                  unawaited(_saveEntries(next));
                                },
                              ),
                              onTap: () => _editEntry(existing: entry),
                              trailing: IconButton(
                                tooltip: '删除条目',
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: colors.error,
                                ),
                                onPressed: () {
                                  final next = [..._entries]..removeAt(index);
                                  unawaited(_saveEntries(next));
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

class _MemoryEntryDialog extends StatefulWidget {
  const _MemoryEntryDialog({this.initialText});

  final String? initialText;

  @override
  State<_MemoryEntryDialog> createState() => _MemoryEntryDialogState();
}

class _MemoryEntryDialogState extends State<_MemoryEntryDialog> {
  late final _controller = TextEditingController(
    text: widget.initialText ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initialText == null ? '添加记忆条目' : '编辑记忆条目'),
    content: TextField(
      key: const Key('memory-entry-editor'),
      controller: _controller,
      maxLines: 5,
      minLines: 3,
      autofocus: true,
      decoration: const InputDecoration(hintText: '记录关键人物关系、伏笔或世界状态…'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('memory-entry-save'),
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('保存'),
      ),
    ],
  );
}
