// 编辑单个人设的名字、描述与描述的发送位置，保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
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

class _PersonaEditorPageState extends State<PersonaEditorPage> with DraftSave {
  final _form = GlobalKey<FormState>();
  late final Persona _initial =
      widget.persona ?? Persona(id: newOpaqueId(), name: '');
  late final _name = TextEditingController(text: _initial.name);
  late final _description = TextEditingController(text: _initial.description);
  late final _depth = TextEditingController(text: '${_initial.depth}');
  late PersonaPlacement _placement = _initial.placement;
  late PromptRole _role = _initial.role;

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
    if (saving || !validateAndReveal(context, _form.currentState!)) return;
    final draft = _draft;
    await save(() => widget.onSave(draft));
  }

  String? _checkName(String? value) {
    final text = value ?? '';
    if (text.trim().isEmpty) return '请填写名字';
    return PersonaLimits.validName(text) ? null : '名字包含无效字符';
  }

  String? _checkDescription(String? value) =>
      (value ?? '').contains('\u0000') ? '描述包含无效字符' : null;

  @override
  Widget build(BuildContext context) => DraftPageScaffold(
    title: widget.persona == null ? '新建人设' : '编辑人设',
    changes: Listenable.merge([_name, _description, _depth]),
    hasChanges: () => _draft != _initial,
    busy: saving,
    error: saveError,
    onSave: _save,
    body: Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: FormScrollView(
        children: [
          const NyxFieldLabel('名字', required: true),
          TextFormField(
            key: const Key('persona-name'),
            controller: _name,
            maxLength: PersonaLimits.name,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              hintText: '如 旅人 / 侦探 / 自己',
              counterText: '',
            ),
            validator: _checkName,
          ),
          const SizedBox(height: 14),
          const NyxFieldLabel('描述'),
          TextFormField(
            key: const Key('persona-description'),
            controller: _description,
            minLines: 3,
            maxLines: 8,
            maxLength: PersonaLimits.description,
            keyboardType: TextInputType.multiline,
            decoration: const InputDecoration(
              hintText: '描述角色外貌、性格、身份与和角色的关系…',
              counterText: '',
            ),
            validator: _checkDescription,
          ),
          const SizedBox(height: 12),
          PersonaPlacementFields(
            placement: _placement,
            role: _role,
            depth: _depth,
            onPlacementChanged: (value) => setState(() => _placement = value),
            onRoleChanged: (value) => setState(() => _role = value),
          ),
        ],
      ),
    ),
  );
}
