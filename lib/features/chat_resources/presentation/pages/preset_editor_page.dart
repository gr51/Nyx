// 编辑一个预设：名称、可整体收起展开并分页的提示词列表、采样参数与格式；保存失败时保留草稿。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/context_token_field.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/services/preset_compatibility.dart';
import '../../domain/services/preset_rules.dart';
import '../view_models/preset_compatibility_view_model.dart';
import '../view_models/preset_prompts_view_model.dart';
import '../widgets/item_edit.dart';
import '../widgets/preset_compatibility_notice.dart';
import '../widgets/preset_compatibility_scope.dart';
import '../widgets/preset_labels.dart';
import '../widgets/preset_sampling_fields.dart';
import '../widgets/resource_form.dart';
import 'preset_prompt_editor_page.dart';

class PresetEditorPage extends StatefulWidget {
  const PresetEditorPage({super.key, this.preset, required this.onSave});

  /// The preset to change, or null to start one from the standard prompts.
  final Preset? preset;

  /// Stores the preset. Returns null on success, otherwise the reason to
  /// show; the page then stays open with the draft intact.
  final Future<String?> Function(Preset preset) onSave;

  @override
  State<PresetEditorPage> createState() => _PresetEditorPageState();
}

enum _PresetEditorTab { prompts, sampling, format }

class _PresetEditorPageState extends State<PresetEditorPage> with DraftSave {
  static const _pageSize = 15;

  final _form = GlobalKey<FormState>();
  var _tab = _PresetEditorTab.prompts;
  PresetCompatibility get _compatibility => PresetCompatibilityScope.of(context);
  late final Preset _initial = widget.preset?.stSource == null
      ? widget.preset ?? newPresetDraft(id: newOpaqueId())
      : _compatibility.prepareEditorDraft(widget.preset!);
  late Preset _source = _initial;
  late final _name = TextEditingController(text: _initial.name);
  late final _newChat = TextEditingController(text: _initial.newChatPrompt);
  late final _newExample = TextEditingController(
    text: _initial.newExampleChatPrompt,
  );
  late final _sampling = PresetSamplingDraft(_initial.sampling);
  late final _contextTokens = TextEditingController(
    text: '${_initial.contextTokens ?? ''}',
  );
  late final _prompts = PresetPromptsViewModel(_initial.prompts);
  final _search = TextEditingController();
  bool _promptsCollapsed = false;
  int _page = 0;
  late bool _squash = _initial.squashSystemMessages;

  @override
  void dispose() {
    _name.dispose();
    _newChat.dispose();
    _newExample.dispose();
    _sampling.dispose();
    _contextTokens.dispose();
    _search.dispose();
    _prompts.dispose();
    super.dispose();
  }

  Preset get _draft => _source.copyWith(
    name: _name.text.trim(),
    prompts: _prompts.prompts,
    sampling: _sampling.value,
    contextTokens: () => int.tryParse(_contextTokens.text.trim()),
    newChatPrompt: _newChat.text,
    newExampleChatPrompt: _newExample.text,
    squashSystemMessages: _squash,
  );

  Future<void> _save() async {
    if (saving) return;
    if (checkResourceName(_name.text) != null &&
        _tab != _PresetEditorTab.prompts) {
      setState(() => _tab = _PresetEditorTab.prompts);
    }
    if (!validateAndReveal(context, _form.currentState!)) return;
    final draft = _draft;
    switch (checkPreset(draft)) {
      case PresetProblem.tooLarge:
        return failSave('提示词总长度超出限制。');
      case PresetProblem.invalid:
        return failSave('提示词结构无效，请检查后重试。');
      case null:
        if (draft.stSource != null) {
          final error = validatePresetArchiveEdits(
            draft,
            compatibility: _compatibility,
          );
          if (error != null) return failSave(error);
        }
        await save(() => widget.onSave(draft));
    }
  }

  Future<ItemEdit<PresetPrompt>?> _openPrompt(
    PresetPrompt prompt, {
    bool isNew = false,
  }) => Navigator.of(context).push<ItemEdit<PresetPrompt>>(
    MaterialPageRoute(
      builder: (_) => PresetPromptEditorPage(
        prompt: prompt,
        isNew: isNew,
        contentLimit: _prompts.contentLimitFor(isNew ? null : prompt.id),
        canEditGeneration:
            _source.stSource?.bindingVersion !=
            StPresetBindingVersion.normalOnly,
      ),
    ),
  );

  void _report(String? problem) {
    if (problem != null) failSave(problem);
  }

  Future<void> _editPrompt(String id) async {
    if (saving) return;
    final current = _prompts.promptById(id);
    if (current == null) return;
    final edit = await _openPrompt(current);
    if (!mounted || edit == null || saving) return;
    _report(switch (edit) {
      ItemChanged(:final value) => _prompts.updatePrompt(id, value),
      ItemRemoved() => _prompts.remove(id),
    });
  }

  Future<void> _addPrompt() async {
    if (saving || !_prompts.canAdd) return;
    final edit = await _openPrompt(
      PresetPrompt(id: newOpaqueId(), name: ''),
      isNew: true,
    );
    if (!mounted || edit is! ItemChanged<PresetPrompt> || saving) return;
    _report(_prompts.add(edit.value));
  }

  Future<void> _restore(PresetSlot slot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复缺失的内置提示词？'),
        content: Text(presetSlotLabel(slot)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true && !saving) {
      _report(_prompts.restoreMissing(slot));
    }
  }

  void _togglePromptsCollapsed() {
    setState(() => _promptsCollapsed = !_promptsCollapsed);
  }

  String? _checkHeading(String? value) =>
      (value ?? '').contains('\u0000') ? '包含无效字符' : null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _prompts,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final canAdd = _prompts.canAdd;
    final visible = _prompts.visiblePrompts;
    final enabledCount = _prompts.prompts.where((p) => p.enabled).length;
    final totalCount = visible.length;
    final totalPages =
        totalCount == 0 ? 1 : (totalCount / _pageSize).ceil();
    final currentPage = _page.clamp(0, totalPages - 1);
    final pageStart = currentPage * _pageSize;
    final pageEnd = math.min(totalCount, pageStart + _pageSize);
    final pageItems =
        totalCount == 0 ? const <PresetPrompt>[] : visible.sublist(pageStart, pageEnd);

    return DraftPageScaffold(
      title: widget.preset == null ? '新建预设' : '编辑预设',
      changes: Listenable.merge([
        _name,
        _newChat,
        _newExample,
        ..._sampling.controllers,
        _contextTokens,
        _prompts,
      ]),
      hasChanges: () => _draft != _initial,
      busy: saving,
      error: saveError,
      onSave: _save,
      body: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: NyxSegmentedControl<_PresetEditorTab>(
                compact: true,
                segments: [
                  NyxSegment(
                    value: _PresetEditorTab.prompts,
                    label: '提示词 ($enabledCount/${_prompts.prompts.length})',
                  ),
                  const NyxSegment(
                    value: _PresetEditorTab.sampling,
                    label: '采样',
                  ),
                  const NyxSegment(
                    value: _PresetEditorTab.format,
                    label: '格式',
                  ),
                ],
                selected: _tab,
                onChanged: (next) => setState(() => _tab = next),
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.6,
              color: nyx.border.withValues(alpha: 0.55),
            ),
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                children: [
                  CustomScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverFormFields(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        children: [
                          Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const NyxFieldLabel('名称', required: true),
                                  TextFormField(
                                    key: const Key('preset-name'),
                                    controller: _name,
                                    maxLength: ResourceCatalogLimits.name,
                                    textInputAction: TextInputAction.next,
                                    decoration: const InputDecoration(
                                      hintText: '为这套预设命名',
                                      counterText: '',
                                      errorMaxLines: 2,
                                    ),
                                    validator: checkResourceName,
                                  ),
                                  if (_source.stSource != null) ...[
                                    const SizedBox(height: 12),
                                    PresetCompatibilityNotice(
                                      preset: _draft,
                                      readDraft: () => _draft,
                                      showOrder: true,
                                      onOrderChanged: saving
                                          ? null
                                          : (value) {
                                              _source = value;
                                              _prompts.replacePrompts(
                                                value.prompts,
                                              );
                                            },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      SliverToBoxAdapter(
                        child: FormSectionHeader(
                          '提示词列表',
                          action: Flexible(
                            flex: 0,
                            child: Wrap(
                              spacing: 2,
                              runSpacing: 2,
                              alignment: WrapAlignment.end,
                              children: [
                                if (_prompts.prompts.isNotEmpty)
                                  TextButton.icon(
                                    key: const Key(
                                      'preset-toggle-prompts-collapse',
                                    ),
                                    onPressed: _togglePromptsCollapsed,
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      minimumSize: const Size(0, 36),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    icon: Icon(
                                      _promptsCollapsed
                                          ? Icons.unfold_more_rounded
                                          : Icons.unfold_less_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _promptsCollapsed ? '展开全部' : '收起全部',
                                    ),
                                  ),
                                TextButton.icon(
                                  onPressed: canAdd ? _addPrompt : null,
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  icon: const Icon(Icons.add_rounded, size: 17),
                                  label: const Text('添加'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_promptsCollapsed)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            child: Card(
                              key: const Key(
                                'preset-prompts-collapsed-summary',
                              ),
                              margin: EdgeInsets.zero,
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                dense: true,
                                leading: Icon(
                                  Icons.unfold_more_rounded,
                                  size: 19,
                                  color: nyx.muted,
                                ),
                                title: Text(
                                  '已收起全部提示词（共 ${_prompts.prompts.length} 项，已启用 $enabledCount 项）',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Text(
                                  '展开',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: nyx.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onTap: _togglePromptsCollapsed,
                              ),
                            ),
                          ),
                        )
                      else ...[
                        SliverFormFields(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          children: [
                            NyxSearchCapsule(
                              controller: _search,
                              compact: true,
                              onChanged: (value) {
                                if (_page != 0) setState(() => _page = 0);
                                _prompts.search(value);
                              },
                              hintText: '搜索提示词名称或正文',
                            ),
                            if (_prompts.missingSlots.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: PopupMenuButton<PresetSlot>(
                                  tooltip: '恢复缺失内置项',
                                  onSelected: _restore,
                                  itemBuilder: (_) => [
                                    for (final slot in _prompts.missingSlots)
                                      PopupMenuItem(
                                        value: slot,
                                        child: Text(presetSlotLabel(slot)),
                                      ),
                                  ],
                                  child: AbsorbPointer(
                                    child: TextButton.icon(
                                      onPressed: () {},
                                      icon: const Icon(
                                        Icons.restore_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('恢复缺失内置项'),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (pageItems.isEmpty)
                          SliverToBoxAdapter(
                            child: _prompts.isSearching
                                ? const NyxEmptyNote('没有匹配的提示词')
                                : const NyxEmptyNote('还没有提示词'),
                          )
                        else ...[
                          SliverPadding(
                            padding: EdgeInsets.only(
                              bottom: totalPages > 1 ? 10 : 28,
                            ),
                            sliver: SliverReorderableList(
                              itemCount: pageItems.length,
                              onReorderItem: (from, to) => _prompts.reorder(
                                pageStart + from,
                                pageStart + to,
                              ),
                              itemBuilder: (context, index) {
                                final prompt = pageItems[index];
                                final isFirst = index == 0;
                                final isLast = index == pageItems.length - 1;
                                return _PresetPromptRow(
                                  key: ValueKey(prompt.id),
                                  prompt: prompt,
                                  index: _prompts.isSearching ? null : index,
                                  isFirst: isFirst,
                                  isLast: isLast,
                                  canDuplicate: prompt.slot == null && canAdd,
                                  onEdit: () => _editPrompt(prompt.id),
                                  onDuplicate: () =>
                                      _report(_prompts.duplicate(prompt.id)),
                                  onToggleEnabled:
                                      prompt.slot == PresetSlot.history
                                      ? null
                                      : (enabled) => _prompts.toggle(
                                          prompt.id,
                                          enabled,
                                        ),
                                );
                              },
                            ),
                          ),
                          if (totalPages > 1)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  28,
                                ),
                                child: _PresetPaginationBar(
                                  currentPage: currentPage,
                                  totalPages: totalPages,
                                  rangeLabel:
                                      '${pageStart + 1}–$pageEnd / $totalCount',
                                  onSelectPage: (next) =>
                                      setState(() => _page = next),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ],
                  ),
                  FormScrollView(
                    children: [
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '留空的项不发送，由模型服务决定。',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 12),
                              PresetSamplingFields(draft: _sampling),
                              const SizedBox(height: 12),
                              ContextTokenField(
                                controller: _contextTokens,
                                maxTokens: ResourceCatalogLimits.contextTokens,
                                emptyHint: '留空沿用模型默认',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  FormScrollView(
                    children: [
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const NyxFieldLabel('对话开始标记'),
                              TextFormField(
                                key: const Key('preset-new-chat'),
                                controller: _newChat,
                                maxLength: ResourceCatalogLimits.presetHeading,
                                decoration: const InputDecoration(
                                  hintText: '可选',
                                  helperText: '作为系统消息放在对话记录之前，留空不发送',
                                  helperMaxLines: 2,
                                  errorMaxLines: 2,
                                  counterText: '',
                                ),
                                validator: _checkHeading,
                              ),
                              const SizedBox(height: 12),
                              const NyxFieldLabel('示例对话标记'),
                              TextFormField(
                                key: const Key('preset-new-example'),
                                controller: _newExample,
                                maxLength: ResourceCatalogLimits.presetHeading,
                                decoration: const InputDecoration(
                                  hintText: '可选',
                                  helperText: '放在每段示例对话之前，留空不添加',
                                  helperMaxLines: 2,
                                  errorMaxLines: 2,
                                  counterText: '',
                                ),
                                validator: _checkHeading,
                              ),
                              const SizedBox(height: 8),
                              SwitchListTile(
                                key: const Key('preset-squash'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('合并相邻的系统消息'),
                                value: _squash,
                                onChanged: (value) =>
                                    setState(() => _squash = value),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetPromptRow extends StatelessWidget {
  const _PresetPromptRow({
    super.key,
    required this.prompt,
    required this.index,
    required this.isFirst,
    required this.isLast,
    required this.canDuplicate,
    required this.onEdit,
    required this.onDuplicate,
    required this.onToggleEnabled,
  });

  final PresetPrompt prompt;
  final int? index;
  final bool isFirst;
  final bool isLast;
  final bool canDuplicate;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final ValueChanged<bool>? onToggleEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(14) : Radius.zero,
      bottom: isLast ? const Radius.circular(14) : Radius.zero,
    );
    final summary = presetPromptSummary(prompt);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: nyx.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border(
              top: isFirst
                  ? BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8)
                  : BorderSide.none,
              left: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
              right: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
              bottom: BorderSide(
                color: nyx.border.withValues(alpha: isLast ? 0.7 : 0.45),
                width: isLast ? 0.8 : 0.6,
              ),
            ),
          ),
          child: InkWell(
            onTap: onEdit,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                index == null ? 14 : 4,
                8,
                8,
                8,
              ),
              child: Row(
                children: [
                  if (index case final i?)
                    ReorderableDragStartListener(
                      index: i,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 18,
                          color: nyx.muted.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: prompt.enabled ? 1 : 0.48,
                      duration: NyxMotion.duration(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            prompt.name.isEmpty ? '未命名提示词' : prompt.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (summary.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (canDuplicate)
                    IconButton(
                      tooltip: '复制',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 34,
                        height: 34,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onDuplicate,
                      icon: Icon(
                        Icons.copy_outlined,
                        size: 16,
                        color: nyx.muted,
                      ),
                    ),
                  if (onToggleEnabled != null) ...[
                    const SizedBox(width: 2),
                    Transform.scale(
                      scale: 0.84,
                      child: Semantics(
                        label: '启用${prompt.name}',
                        child: Switch(
                          value: prompt.enabled,
                          onChanged: onToggleEnabled,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetPaginationBar extends StatelessWidget {
  const _PresetPaginationBar({
    required this.currentPage,
    required this.totalPages,
    required this.rangeLabel,
    required this.onSelectPage,
  });

  final int currentPage;
  final int totalPages;
  final String rangeLabel;
  final ValueChanged<int> onSelectPage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Material(
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton.icon(
              onPressed: currentPage > 0
                  ? () => onSelectPage(currentPage - 1)
                  : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.chevron_left_rounded, size: 18),
              label: const Text('上一页'),
            ),
            PopupMenuButton<int>(
              tooltip: '选择页码',
              onSelected: onSelectPage,
              itemBuilder: (_) => [
                for (var i = 0; i < totalPages; i++)
                  PopupMenuItem(
                    value: i,
                    child: Text('第 ${i + 1} 页'),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '第 ${currentPage + 1}/$totalPages 页 · $rangeLabel',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.arrow_drop_down_rounded, size: 18, color: nyx.muted),
                  ],
                ),
              ),
            ),
            TextButton(
              onPressed: currentPage + 1 < totalPages
                  ? () => onSelectPage(currentPage + 1)
                  : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('下一页'),
                  SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 18),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
