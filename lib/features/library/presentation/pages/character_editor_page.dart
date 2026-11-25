// 创建或编辑角色卡草稿；未经确认保存不会改动角色库。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';

import '../../domain/models/character_card.dart';
import '../../domain/repositories/character_repository.dart';
import '../view_models/character_editor_view_model.dart';
import '../widgets/character_card_fields.dart';

class CharacterEditorPage extends StatefulWidget {
  const CharacterEditorPage({super.key, required this.repository, this.character});
  final CharacterRepository repository;
  final CharacterCard? character;
  @override
  State<CharacterEditorPage> createState() => _CharacterEditorPageState();
}

class _CharacterEditorPageState extends State<CharacterEditorPage> {
  final _form = GlobalKey<FormState>();
  late final _draft = CharacterEditorViewModel(widget.repository, widget.character);
  @override
  void dispose() { _draft.dispose(); super.dispose(); }
  Future<void> _save() async {
    if (_draft.saving || !validateAndReveal(context, _form.currentState!)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (await _draft.save() && mounted) Navigator.of(context).pop(true);
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _draft,
    builder: (context, _) => DraftPageScaffold(
      title: switch (widget.character?.source) {
        null => '新建角色',
        TestCharacterSource.builtIn => '创建副本',
        _ => '编辑角色',
      },
      changes: _draft, hasChanges: () => _draft.hasChanges,
      busy: _draft.saving, error: _draft.error, onSave: _save,
      body: ExcludeFocus(
        excluding: _draft.saving,
        child: Form(key: _form, autovalidateMode: AutovalidateMode.onUserInteraction,
          child: FormScrollView(children: [CharacterCardFields(draft: _draft)])),
      ),
    ),
  );
}
