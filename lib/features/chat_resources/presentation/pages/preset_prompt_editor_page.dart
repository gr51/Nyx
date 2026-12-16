// 编辑预设条目的正文、发送身份、位置与生成时机，改动随预设保存。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/services/preset_rules.dart';
import '../widgets/item_edit.dart';
import '../widgets/preset_labels.dart';
import '../widgets/resource_form.dart';
import '../widgets/macro_insertion_button.dart';

/// Pops with an [ItemEdit] of the prompt, or nothing when left unchanged.
class PresetPromptEditorPage extends StatefulWidget {
  const PresetPromptEditorPage({
    super.key,
    required this.prompt,
    this.isNew = false,
    this.contentLimit = ResourceCatalogLimits.promptContent,
    this.canEditGeneration = true,
  });

  final PresetPrompt prompt;

  /// A prompt that is not in the preset yet: leaving without text adds none.
  final bool isNew;
  final int contentLimit;
  final bool canEditGeneration;

  @override
  State<PresetPromptEditorPage> createState() => _PresetPromptEditorPageState();
}

class _PresetPromptEditorPageState extends State<PresetPromptEditorPage> {
  final _form = GlobalKey<FormState>();
  final _contentFocus = FocusNode();
  late final PresetPrompt _initial = widget.prompt;
  late final _name = TextEditingController(text: _initial.name);
  late final _content = TextEditingController(text: _initial.content);
  late final _depth = TextEditingController(
    text: '${_initial.depth ?? PresetPrompt.defaultDepth}',
  );
  late final _order = TextEditingController(text: '${_initial.order}');
  late PromptRole _role = _initial.role;
  late bool _inChat = _initial.depth != null;
  late bool _cardOverride = _initial.cardOverride;
  late bool _enabled = _initial.enabled;
  late PresetGenerationTriggers _generationTriggers = _initial.generationTriggers;
  String? _error;

  PresetSlot? get _slot => _initial.slot;
  bool get _placeable => _slot?.allowsDepth ?? true;

  @override
  void dispose() {
    _contentFocus.dispose();
    for (final controller in [_name, _content, _depth, _order]) {
      controller.dispose();
    }
    super.dispose();
  }

  PresetPrompt get _draft => _initial.copyWith(
    name: _name.text.trim(),
    content: _content.text,
    role: _role,
    enabled: _enabled,
    cardOverride: _cardOverride,
    generationTriggers: _generationTriggers,
    // Hidden fields are unchecked, so fall back to what was opened.
    depth: () => _inChat
        ? int.tryParse(_depth.text) ??
              _initial.depth ??
              PresetPrompt.defaultDepth
        : null,
    order: int.tryParse(_order.text) ?? _initial.order,
  );

  void _toggleGenerationMode(PromptGenerationMode mode, bool selected) {
    final modes = _generationTriggers.modes.toSet();
    if (selected) {
      modes.add(mode);
    } else {
      modes.remove(mode);
    }
    setState(() {
      _generationTriggers = modes.isEmpty
          ? const PresetGenerationTriggers.unrestricted()
          : PresetGenerationTriggers.only(modes);
    });
  }

  void _done() {
    if (!validateAndReveal(context, _form.currentState!)) return;
    if (_draft.content.length > widget.contentLimit) {
      final s = NyxStrings.of(context);
      setState(
        () => _error = s.text(
          '提示词总长度超出限制，请缩短正文。',
          'Total prompt length exceeds limit. Please shorten the content.',
        ),
      );
      return;
    }
    Navigator.of(context).pop(ItemChanged(_draft));
  }

  Future<void> _restoreDefaults() async {
    final source = standardPresetPrompts()
        .where((prompt) => prompt.slot == _slot)
        .firstOrNull;
    if (source == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('恢复此内置提示词的默认值？', 'Restore default for this built-in prompt?')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.text('恢复', 'Restore')),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    if (source.content.length > widget.contentLimit) {
      final s = NyxStrings.of(context);
      setState(
        () => _error = s.text(
          '恢复后总长度超出限制，草稿未更改。',
          'Restoring would exceed the length limit; draft unchanged.',
        ),
      );
      return;
    }
    setState(() {
      _name.text = source.name;
      _content.text = source.content;
      _depth.text = '${source.depth ?? PresetPrompt.defaultDepth}';
      _order.text = '${source.order}';
      _role = source.role;
      _inChat = source.depth != null;
      _cardOverride = source.cardOverride;
      _enabled = source.enabled;
      _generationTriggers = source.generationTriggers;
      _error = null;
    });
  }

  Future<void> _remove() async {
    final s = NyxStrings.of(context);
    if (!await confirmDelete(
      context,
      _initial.name,
      message: s.text('保存预设后生效。', 'Takes effect after saving the preset.'),
    )) {
      return;
    }
    if (mounted) Navigator.of(context).pop(const ItemRemoved<PresetPrompt>());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final slot = _slot;
    return DraftPageScaffold(
      title: widget.isNew
          ? s.text('添加提示词', 'Add Prompt')
          : s.text('编辑提示词', 'Edit Prompt'),
      changes: Listenable.merge([_name, _content, _depth, _order]),
      hasChanges: () => _draft != _initial,
      onSave: _done,
      saveLabel: s.text('完成', 'Done'),
      error: _error,
      actions: [
        if (slot != null)
          IconButton(
            tooltip: s.text('恢复默认值', 'Restore Defaults'),
            onPressed: _restoreDefaults,
            icon: const Icon(Icons.restore),
          ),
        if (slot == null && !widget.isNew)
          IconButton(
            tooltip: s.delete,
            onPressed: _remove,
            icon: const Icon(Icons.delete_outline),
          ),
      ],
      body: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: FormScrollView(
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NyxFieldLabel(s.text('名称', 'Name'), required: true),
                    TextFormField(
                      key: const Key('preset-prompt-name'),
                      controller: _name,
                      maxLength: ResourceCatalogLimits.name,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        hintText: s.text('为这条提示词命名', 'Name this prompt'),
                        counterText: '',
                        errorMaxLines: 2,
                      ),
                      validator: (value) => checkResourceName(value, s),
                    ),
                    if (_initial.hasContent) ...[
                      const SizedBox(height: 14),
                      NyxFieldLabel(s.text('正文', 'Content')),
                      TextFormField(
                        key: const Key('preset-prompt-content'),
                        controller: _content,
                        focusNode: _contentFocus,
                        minLines: 3,
                        maxLines: 9,
                        maxLength: ResourceCatalogLimits.promptContent,
                        keyboardType: TextInputType.multiline,
                        decoration: InputDecoration(
                          hintText: s.text('编写系统或上下文提示词…', 'Write system or context prompt…'),
                          counterText: '',
                          errorMaxLines: 2,
                        ),
                        validator: (value) =>
                            (value ?? '').contains('\u0000')
                            ? s.text('正文包含无效字符', 'Content contains invalid characters')
                            : null,
                      ),
                      const SizedBox(height: 4),
                      MacroInsertionButton(
                        controller: _content,
                        focusNode: _contentFocus,
                        maxLength: widget.contentLimit,
                      ),
                    ],
                    if (slot != null && !slot.hasContent) ...[
                      const SizedBox(height: 12),
                      Text(
                        presetSlotSource(slot, s),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (slot != null && slot.hasContent) ...[
                      const SizedBox(height: 4),
                      SwitchListTile(
                        key: const Key('preset-prompt-card-override'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.text('允许角色卡替换', 'Allow Character Card Override')),
                        subtitle: Text(presetSlotSource(slot, s)),
                        value: _cardOverride,
                        onChanged: (value) =>
                            setState(() => _cardOverride = value),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_slot != PresetSlot.history || _placeable) ...[
              const SizedBox(height: 14),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The history is sent as it was said; every other prompt,
                      // the examples included, is sent as the role chosen here.
                      if (_slot != PresetSlot.history)
                        PromptRoleSelector(
                          role: _role,
                          onChanged: (value) => setState(() => _role = value),
                        ),
                      if (slot != PresetSlot.history &&
                          widget.canEditGeneration) ...[
                        const SizedBox(height: 16),
                        Text(s.text('生成时机', 'Triggers'), style: theme.textTheme.labelLarge),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            NyxOptionChip(
                              key: const Key('preset-prompt-trigger-any'),
                              label: s.text('不限', 'Any'),
                              selected: _generationTriggers.isUnrestricted,
                              onTap: () {
                                if (!_generationTriggers.isUnrestricted) {
                                  setState(() {
                                    _generationTriggers =
                                        const PresetGenerationTriggers.unrestricted();
                                  });
                                }
                              },
                            ),
                            for (final mode in PromptGenerationMode.values)
                              NyxOptionChip(
                                key: Key(
                                  'preset-prompt-trigger-${mode.externalName}',
                                ),
                                label: presetGenerationModeLabel(mode, s),
                                selected: _generationTriggers.modes.contains(
                                  mode,
                                ),
                                onTap: () => _toggleGenerationMode(
                                  mode,
                                  !_generationTriggers.modes.contains(mode),
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (_placeable) ...[
                        if (_slot != PresetSlot.history)
                          const SizedBox(height: 16),
                        Text(s.text('位置', 'Position'), style: theme.textTheme.labelLarge),
                        const SizedBox(height: 8),
                        NyxSegmentedControl<bool>(
                          segments: [
                            NyxSegment(value: false, label: s.text('按列表顺序', 'Relative')),
                            NyxSegment(value: true, label: s.text('插入对话', 'In-Chat')),
                          ],
                          selected: _inChat,
                          onChanged: (value) => setState(() => _inChat = value),
                        ),
                        RevealedFields(
                          visible: _inChat,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                PromptNumberField(
                                  key: const Key('preset-prompt-depth'),
                                  controller: _depth,
                                  max: PresetPrompt.maxDepth,
                                ),
                                const SizedBox(height: 14),
                                PromptNumberField(
                                  key: const Key('preset-prompt-order'),
                                  controller: _order,
                                  max: PresetPrompt.maxOrder,
                                  label: s.text('次序', 'Order'),
                                  helper: s.text('同一深度内，数值大的更靠后', 'Higher values appear later at the same depth'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
