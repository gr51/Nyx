// 编辑单个人设（含头像）并复用未保存返回保护，独立控制保存进度与草稿可保存状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_avatar_repository.dart';
import '../view_models/persona_editor_view_model.dart';
import '../widgets/persona_avatar_image.dart';
import '../widgets/persona_avatar_picker.dart';
import '../widgets/persona_placement_fields.dart';

class PersonaEditorPage extends StatefulWidget {
  const PersonaEditorPage({
    super.key,
    this.persona,
    required this.onSave,
    this.avatars,
  });

  /// The persona to change, or null to create one.
  final Persona? persona;

  /// Stores the persona. Returns null on success, otherwise the reason to
  /// show; the page then stays open with the draft intact.
  final Future<String?> Function(Persona persona) onSave;

  /// Null hides the avatar picker.
  final PersonaAvatarRepository? avatars;

  @override
  State<PersonaEditorPage> createState() => _PersonaEditorPageState();
}

class _PersonaEditorPageState extends State<PersonaEditorPage> with DraftSave {
  final _form = GlobalKey<FormState>();
  late final _model = PersonaEditorViewModel(
    widget.persona,
    avatars: widget.avatars,
  );

  Future<void> _pickAvatar() async {
    await _model.pickAvatar();
    if (!mounted) return;
    if (_model.avatarFailure case final issue?) {
      showNyxNotice(
        context,
        personaAvatarIssueMessage(issue, NyxStrings.of(context)),
        isError: true,
      );
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving || !validateAndReveal(context, _form.currentState!)) {
      return;
    }
    final draft = _model.draft;
    final fallbackError = NyxStrings.tr(
      context,
      '无法保存人设，请重试。',
      'Unable to save persona. Please retry.',
    );
    await save(() async {
      try {
        return await widget.onSave(draft);
      } on Exception {
        return fallbackError;
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return DraftPageScaffold(
        title: widget.persona == null
            ? s.text('新建人设', 'New Persona')
            : s.text('编辑人设', 'Edit Persona'),
        changes: _model,
        hasChanges: () => _model.hasChanges,
        busy: saving,
        error: saveError,
        onSave: _save,
        body: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: FormScrollView(
            children: [
              if (widget.avatars case final avatars?) ...[
                PersonaAvatarScope(
                  repository: avatars,
                  child: PersonaAvatarPicker(
                    name: _model.name.text,
                    avatarId: _model.avatarId,
                    busy: _model.pickingAvatar,
                    onPick: _model.canPickAvatar ? _pickAvatar : null,
                    onRemove: _model.avatarId != null && _model.canPickAvatar
                        ? _model.removeAvatar
                        : null,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              NyxFieldLabel(s.text('名字', 'Name'), required: true),
              TextFormField(
                key: const Key('persona-name'),
                controller: _model.name,
                maxLength: PersonaLimits.name,
                textInputAction: TextInputAction.next,
                scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
                decoration: InputDecoration(
                  hintText: s.text('如 旅人 / 侦探 / 自己', 'e.g. Traveler / Detective / Yourself'),
                  counterText: '',
                  errorMaxLines: 2,
                ),
                validator: (value) => _model.checkName(value, s),
              ),
              const SizedBox(height: 14),
              NyxFieldLabel(s.text('描述', 'Description')),
              TextFormField(
                key: const Key('persona-description'),
                controller: _model.description,
                minLines: 3,
                maxLines: 8,
                maxLength: PersonaLimits.description,
                keyboardType: TextInputType.multiline,
                scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
                decoration: InputDecoration(
                  hintText: s.text('描述角色外貌、性格、身份与和角色的关系…', 'Describe appearance, personality, identity, and relationship...'),
                  counterText: '',
                  errorMaxLines: 2,
                ),
                validator: (value) => _model.checkDescription(value, s),
              ),
              const SizedBox(height: 12),
              PersonaPlacementFields(
                placement: _model.placement,
                role: _model.role,
                depth: _model.depth,
                onPlacementChanged: _model.changePlacement,
                onRoleChanged: _model.changeRole,
              ),
            ],
          ),
        ),
      );
    },
  );
}
