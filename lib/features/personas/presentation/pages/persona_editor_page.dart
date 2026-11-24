// 编辑单个人设的名字、描述与描述的发送位置，保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';
import '../widgets/persona_placement_fields.dart';

class PersonaEditorPage extends StatefulWidget {
  const PersonaEditorPage({super.key, this.persona, required this.onSave});

  /// The persona to change, or null to create one.
  final Persona? persona;

  /// Stores the persona. Returns null on success, otherwise the reason to
  /// show; the page then stays open with the draft intact.
  final Future<String?> Function(Persona persona) onSave;

  @override
  State<PersonaEditorPage> createState() => _PersonaEditorPageState();
}

class _PersonaEditorPageState extends State<PersonaEditorPage> {
  final _form = GlobalKey<FormState>();
  late final Persona _initial =
      widget.persona ?? Persona(id: newOpaqueId(), name: '');
  late final _name = TextEditingController(text: _initial.name);
  late final _description = TextEditingController(text: _initial.description);
  late final _depth = TextEditingController(text: '${_initial.depth}');
  late PersonaPlacement _placement = _initial.placement;
  late PromptRole _role = _initial.role;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _depth.dispose();
    super.dispose();
  }

  Persona get _draft => Persona(
    id: _initial.id,
    name: _name.text.trim(),
    description: _description.text,
    placement: _placement,
    // The field is hidden, and so unchecked, unless the depth is in use.
    depth: int.tryParse(_depth.text) ?? _initial.depth,
    role: _role,
  );

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await widget.onSave(_draft);
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = failure;
    });
  }

  Future<void> _leave() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('放弃未保存的修改？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('放弃'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  String? _checkName(String? value) {
    final text = value ?? '';
    if (text.trim().isEmpty) return '请填写名字';
    return PersonaLimits.validName(text) ? null : '名字包含无效字符';
  }

  String? _checkDescription(String? value) =>
      (value ?? '').contains('\u0000') ? '描述包含无效字符' : null;

  @override
  Widget build(BuildContext context) {
    // Going back is free until something differs from what was opened.
    return ListenableBuilder(
      listenable: Listenable.merge([_name, _description, _depth]),
      builder: (context, child) => PopScope(
        canPop: !_busy && _draft == _initial,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy) _leave();
        },
        child: child!,
      ),
      child: NyxPageScaffold(
        title: widget.persona == null ? '新建人设' : '编辑人设',
        actions: [
          TextButton(onPressed: _busy ? null : _save, child: const Text('保存')),
        ],
        body: AbsorbPointer(
          absorbing: _busy,
          child: Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                TextFormField(
                  key: const Key('persona-name'),
                  controller: _name,
                  maxLength: PersonaLimits.name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '名字'),
                  validator: _checkName,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('persona-description'),
                  controller: _description,
                  minLines: 6,
                  maxLines: 14,
                  maxLength: PersonaLimits.description,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: '描述',
                    alignLabelWithHint: true,
                  ),
                  validator: _checkDescription,
                ),
                const SizedBox(height: 12),
                PersonaPlacementFields(
                  placement: _placement,
                  role: _role,
                  depth: _depth,
                  onPlacementChanged: (value) =>
                      setState(() => _placement = value),
                  onRoleChanged: (value) => setState(() => _role = value),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
