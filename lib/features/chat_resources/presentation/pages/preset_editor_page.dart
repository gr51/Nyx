// 编辑一个预设：名称、提示词条目的顺序与开关、采样参数与格式；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/preset_rules.dart';
import '../widgets/editable_item_tile.dart';
import '../widgets/item_edit.dart';
import '../widgets/preset_labels.dart';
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
  late final Preset _initial =
      widget.preset ?? newPresetDraft(id: newOpaqueId());
  late final _name = TextEditingController(text: _initial.name);
  late final _newChat = TextEditingController(text: _initial.newChatPrompt);
  late final _newExample = TextEditingController(
    text: _initial.newExampleChatPrompt,
  );
  late final _sampling = PresetSamplingDraft(_initial.sampling);
  late final List<PresetPrompt> _prompts = List.of(_initial.prompts);
  late bool _squash = _initial.squashSystemMessages;

  @override
  void dispose() {
    _name.dispose();
    _newChat.dispose();
    _newExample.dispose();
    _sampling.dispose();
    super.dispose();
  }

  Preset get _draft => _initial.copyWith(
    name: _name.text.trim(),
    prompts: _prompts,
    sampling: _sampling.value,
    newChatPrompt: _newChat.text,
    newExampleChatPrompt: _newExample.text,
    squashSystemMessages: _squash,
  );

  Future<void> _save() async {
    if (saving || !validateAndReveal(context, _form.currentState!)) return;
    final draft = _draft;
    if (checkPreset(draft) == PresetProblem.tooLarge) {
      return failSave('提示词总长度超出限制。');
    }
    await save(() => widget.onSave(draft));
  }

  Future<ItemEdit<PresetPrompt>?> _openPrompt(
    PresetPrompt prompt, {
    bool isNew = false,
  }) => Navigator.of(context).push<ItemEdit<PresetPrompt>>(
    MaterialPageRoute(
      builder: (_) => PresetPromptEditorPage(prompt: prompt, isNew: isNew),
    ),
  );

  Future<void> _editPrompt(String id) async {
    final current = _prompts.firstWhere((prompt) => prompt.id == id);
    final edit = await _openPrompt(current);
    if (!mounted || edit == null) return;
    setState(() {
      final index = _prompts.indexWhere((prompt) => prompt.id == id);
      if (index >= 0) applyItemEdit(_prompts, index, edit);
    });
  }

  Future<void> _addPrompt() async {
    final edit = await _openPrompt(
      PresetPrompt(id: newOpaqueId(), name: ''),
      isNew: true,
    );
    if (!mounted || edit is! ItemChanged<PresetPrompt>) return;
    setState(() {
      // Instructions usually stand above the conversation.
      final history = _prompts.indexWhere(
        (prompt) => prompt.slot == PresetSlot.history,
      );
      _prompts.insert(history < 0 ? _prompts.length : history, edit.value);
    });
  }

  void _reorder(int from, int to) => setState(() {
    _prompts.insert(to, _prompts.removeAt(from));
  });

  String? _checkName(String? value) {
    final text = value ?? '';
    if (text.trim().isEmpty) return '请填写名称';
    return ResourceCatalogLimits.validLabel(
          text.trim(),
          ResourceCatalogLimits.name,
        )
        ? null
        : '名称包含无效字符';
  }

  String? _checkHeading(String? value) =>
      (value ?? '').contains('\u0000') ? '包含无效字符' : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canAdd = _prompts.length < ResourceCatalogLimits.prompts;
    return DraftPageScaffold(
      title: widget.preset == null ? '新建预设' : '编辑预设',
      changes: Listenable.merge([
        _name,
        _newChat,
        _newExample,
        ..._sampling.controllers,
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
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              children: [
                TextFormField(
                  key: const Key('preset-name'),
                  controller: _name,
                  maxLength: ResourceCatalogLimits.name,
                  decoration: const InputDecoration(labelText: '名称'),
                  validator: _checkName,
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: FormSectionHeader(
                '提示词',
                action: TextButton.icon(
                  onPressed: canAdd ? _addPrompt : null,
                  icon: const Icon(Icons.add),
                  label: const Text('添加'),
                ),
              ),
            ),
            SliverReorderableList(
              itemCount: _prompts.length,
              onReorderItem: _reorder,
              proxyDecorator: (child, _, animation) => Material(
                elevation: 6,
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                child: child,
              ),
              itemBuilder: (context, index) {
                final prompt = _prompts[index];
                return EditableItemTile(
                  key: ValueKey(prompt.id),
                  title: prompt.name,
                  summary: presetPromptSummary(prompt),
                  enabled: prompt.enabled,
                  index: index,
                  onTap: () => _editPrompt(prompt.id),
                  // The conversation itself is always sent.
                  onToggle: prompt.slot == PresetSlot.history
                      ? null
                      : (enabled) => setState(
                          () => _prompts[index] = prompt.copyWith(
                            enabled: enabled,
                          ),
                        ),
                );
              },
            ),
            const SliverToBoxAdapter(child: FormSectionHeader('采样')),
            SliverFormFields(
              children: [
                Text(
                  '留空的项不发送，由模型服务决定。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                PresetSamplingFields(draft: _sampling),
              ],
            ),
            const SliverToBoxAdapter(child: FormSectionHeader('格式')),
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
              children: [
                TextFormField(
                  key: const Key('preset-new-chat'),
                  controller: _newChat,
                  maxLength: ResourceCatalogLimits.presetHeading,
                  decoration: const InputDecoration(
                    labelText: '对话开始标记',
                    helperText: '作为系统消息放在对话记录之前，留空不发送',
                  ),
                  validator: _checkHeading,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('preset-new-example'),
                  controller: _newExample,
                  maxLength: ResourceCatalogLimits.presetHeading,
                  decoration: const InputDecoration(
                    labelText: '示例对话标记',
                    helperText: '放在每段示例对话之前，留空不添加',
                  ),
                  validator: _checkHeading,
                ),
                SwitchListTile(
                  key: const Key('preset-squash'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('合并相邻的系统消息'),
                  value: _squash,
                  onChanged: (value) => setState(() => _squash = value),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
