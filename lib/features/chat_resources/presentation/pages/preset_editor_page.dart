// 编辑一个预设：名称、提示词条目的顺序与开关、采样参数与格式；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/context_token_field.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/services/preset_rules.dart';
import '../view_models/preset_compatibility_view_model.dart';
import '../view_models/preset_prompts_view_model.dart';
import '../widgets/editable_item_tile.dart';
import '../widgets/item_edit.dart';
import '../widgets/preset_compatibility_notice.dart';
import '../widgets/preset_labels.dart';
import '../widgets/resource_form.dart';
import '../widgets/preset_sampling_fields.dart';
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

class _PresetEditorPageState extends State<PresetEditorPage> with DraftSave {
  final _form = GlobalKey<FormState>();
  final _promptsKey = GlobalKey();
  final _samplingKey = GlobalKey();
  final _formatKey = GlobalKey();
  late final Preset _initial = preparePresetEditorDraft(
    widget.preset ?? newPresetDraft(id: newOpaqueId()),
  );
  late Preset _source = _initial;
  late final _name = TextEditingController(text: _initial.name);
  late final _newChat = TextEditingController(text: _initial.newChatPrompt);
  late final _newExample = TextEditingController(
    text: _initial.newExampleChatPrompt,
  );
  late final _sampling = PresetSamplingDraft(_initial.sampling);
  late final _contextTokens = TextEditingController(text: '${_initial.contextTokens ?? ''}');
  late final _prompts = PresetPromptsViewModel(_initial.prompts);
  final _search = TextEditingController();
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
    if (saving || !validateAndReveal(context, _form.currentState!)) return;
    final draft = _draft;
    switch (checkPreset(draft)) {
      case PresetProblem.tooLarge:
        return failSave('提示词总长度超出限制。');
      case PresetProblem.invalid:
        return failSave('提示词结构无效，请检查后重试。');
      case null:
        if (validatePresetArchiveEdits(draft) case final error?) {
          return failSave(error);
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
            _source.stSource?.bindingVersion != StPresetBindingVersion.normalOnly,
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

  Future<void> _jumpTo(GlobalKey target) async {
    final context = target.currentContext;
    if (context == null) return;
    await Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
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
    final canAdd = _prompts.canAdd;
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
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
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
                                    _prompts.replacePrompts(value.prompts);
                                  },
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              avatar: const Icon(
                                Icons.notes_rounded,
                                size: 16,
                              ),
                              label: Text('提示词 (${_prompts.prompts.length})'),
                              onPressed: () => _jumpTo(_promptsKey),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.tune_rounded, size: 16),
                              label: const Text('采样参数'),
                              onPressed: () => _jumpTo(_samplingKey),
                            ),
                            ActionChip(
                              avatar: const Icon(
                                Icons.short_text_rounded,
                                size: 16,
                              ),
                              label: const Text('对话格式'),
                              onPressed: () => _jumpTo(_formatKey),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _promptsKey,
                child: FormSectionHeader(
                  '提示词',
                  action: TextButton.icon(
                    onPressed: canAdd ? _addPrompt : null,
                    icon: const Icon(Icons.add),
                    label: const Text('添加'),
                  ),
                ),
              ),
            ),
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                NyxSearchCapsule(
                  controller: _search,
                  onChanged: _prompts.search,
                  hintText: '搜索提示词名称或正文',
                ),
                if (_prompts.missingSlots.isNotEmpty) ...[
                  const SizedBox(height: 10),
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
                        child: OutlinedButton.icon(
                          onPressed: () {},
                          icon: const Icon(Icons.restore_rounded, size: 18),
                          label: const Text('恢复缺失内置项'),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (_prompts.visiblePrompts.isEmpty)
              SliverToBoxAdapter(
                child: _prompts.isSearching
                    ? const NyxEmptyNote('没有匹配的提示词')
                    : const NyxEmptyNote('还没有提示词'),
              ),
            SliverReorderableList(
              itemCount: _prompts.visiblePrompts.length,
              onReorderItem: _prompts.reorder,
              itemBuilder: (context, index) {
                final prompt = _prompts.visiblePrompts[index];
                final custom = prompt.slot == null;
                return Padding(
                  key: ValueKey(prompt.id),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      children: [
                        Expanded(
                          child: EditableItemTile(
                            title: prompt.name,
                            summary: presetPromptSummary(prompt),
                            enabled: prompt.enabled,
                            index: _prompts.isSearching ? null : index,
                            contentPadding: EdgeInsets.only(
                              left: _prompts.isSearching ? 16 : 4,
                              right: custom ? 4 : 12,
                            ),
                            onTap: () => _editPrompt(prompt.id),
                            onToggle: prompt.slot == PresetSlot.history
                                ? null
                                : (enabled) => _prompts.toggle(prompt.id, enabled),
                          ),
                        ),
                        if (custom)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: IconButton(
                              tooltip: '复制提示词',
                              onPressed: canAdd
                                  ? () => _report(_prompts.duplicate(prompt.id))
                                  : null,
                              icon: const Icon(Icons.copy_outlined, size: 20),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _samplingKey,
                child: const FormSectionHeader('采样'),
              ),
            ),
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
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
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _formatKey,
                child: const FormSectionHeader('格式'),
              ),
            ),
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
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
                          onChanged: (value) => setState(() => _squash = value),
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
    );
  }
}
