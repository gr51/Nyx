// 编辑预设中的一条提示词：名称、正文、发送身份与位置；改动随预设一起保存。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/confirm_discard.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../widgets/preset_labels.dart';

/// What the prompt editor hands back to the preset being edited.
sealed class PresetPromptEdit {
  const PresetPromptEdit();
}

final class PresetPromptChanged extends PresetPromptEdit {
  const PresetPromptChanged(this.prompt);
  final PresetPrompt prompt;
}

final class PresetPromptRemoved extends PresetPromptEdit {
  const PresetPromptRemoved();
}

class PresetPromptEditorPage extends StatefulWidget {
  const PresetPromptEditorPage({
    super.key,
    required this.prompt,
    this.isNew = false,
  });

  final PresetPrompt prompt;

  /// A prompt that is not in the preset yet: leaving without text adds none.
  final bool isNew;

  @override
  State<PresetPromptEditorPage> createState() => _PresetPromptEditorPageState();
}

class _PresetPromptEditorPageState extends State<PresetPromptEditorPage> {
  final _form = GlobalKey<FormState>();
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

  PresetSlot? get _slot => _initial.slot;
  bool get _placeable => _slot?.allowsDepth ?? true;

  @override
  void dispose() {
    for (final controller in [_name, _content, _depth, _order]) {
      controller.dispose();
    }
    super.dispose();
  }

  PresetPrompt get _draft => _initial.copyWith(
    name: _name.text.trim(),
    content: _content.text,
    role: _role,
    cardOverride: _cardOverride,
    // Hidden fields are unchecked, so fall back to what was opened.
    depth: () => _inChat
        ? int.tryParse(_depth.text) ??
              _initial.depth ??
              PresetPrompt.defaultDepth
        : null,
    order: int.tryParse(_order.text) ?? _initial.order,
  );

  void _done() {
    if (!validateAndReveal(context, _form.currentState!)) return;
    Navigator.of(context).pop(PresetPromptChanged(_draft));
  }

  Future<void> _leave() async {
    if (await confirmDiscard(context) && mounted) Navigator.of(context).pop();
  }

  Future<void> _remove() async {
    if (!await confirmDelete(context, _initial.name, message: '保存预设后生效。')) {
      return;
    }
    if (mounted) Navigator.of(context).pop(const PresetPromptRemoved());
  }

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slot = _slot;
    return ListenableBuilder(
      listenable: Listenable.merge([_name, _content, _depth, _order]),
      builder: (context, child) => PopScope(
        canPop: _draft == _initial,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: child!,
      ),
      child: NyxPageScaffold(
        title: widget.isNew ? '添加提示词' : '编辑提示词',
        actions: [
          if (slot == null && !widget.isNew)
            IconButton(
              tooltip: '删除',
              onPressed: _remove,
              icon: const Icon(Icons.delete_outline),
            ),
          TextButton(onPressed: _done, child: const Text('完成')),
        ],
        body: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: FormScrollView(
            children: [
              TextFormField(
                key: const Key('preset-prompt-name'),
                controller: _name,
                maxLength: ResourceCatalogLimits.name,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '名称'),
                validator: _checkName,
              ),
              const SizedBox(height: 12),
              if (_initial.hasContent)
                TextFormField(
                  key: const Key('preset-prompt-content'),
                  controller: _content,
                  minLines: 6,
                  maxLines: 16,
                  maxLength: ResourceCatalogLimits.promptContent,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: '正文',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) =>
                      (value ?? '').contains('\u0000') ? '正文包含无效字符' : null,
                ),
              if (slot != null && !slot.hasContent)
                Text(
                  presetSlotSource(slot),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (slot != null && slot.hasContent)
                SwitchListTile(
                  key: const Key('preset-prompt-card-override'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许角色卡替换'),
                  subtitle: Text(presetSlotSource(slot)),
                  value: _cardOverride,
                  onChanged: (value) => setState(() => _cardOverride = value),
                ),
              if (_placeable) ...[
                const SizedBox(height: 20),
                PromptRoleSelector(
                  role: _role,
                  onChanged: (value) => setState(() => _role = value),
                ),
                const SizedBox(height: 20),
                Text('位置', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('按列表顺序')),
                    ButtonSegment(value: true, label: Text('插入对话')),
                  ],
                  selected: {_inChat},
                  onSelectionChanged: (value) =>
                      setState(() => _inChat = value.single),
                ),
                RevealedFields(
                  visible: _inChat,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PromptNumberField(
                          key: const Key('preset-prompt-depth'),
                          controller: _depth,
                          max: PresetPrompt.maxDepth,
                        ),
                        const SizedBox(height: 16),
                        PromptNumberField(
                          key: const Key('preset-prompt-order'),
                          controller: _order,
                          max: PresetPrompt.maxOrder,
                          label: '次序',
                          helper: '同一深度内，数值大的更靠后',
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
    );
  }
}
