// 创建或编辑角色卡草稿与头像；未经确认保存不会改动角色库。
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/form_scroll.dart';

import '../../domain/models/character_card.dart';
import '../../domain/repositories/character_repository.dart';
import '../view_models/character_editor_view_model.dart';
import '../widgets/character_card_fields.dart';

class CharacterEditorPage extends StatefulWidget {
  const CharacterEditorPage({
    super.key,
    required this.repository,
    this.character,
    this.pickPortrait,
    this.pickExpression,
    this.onSaved,
  });
  final CharacterRepository repository;
  final CharacterCard? character;

  /// Same picker as the import preview; validated static image bytes.
  final Future<Uint8List?> Function()? pickPortrait;

  /// 外层装配提供的表情图片选择器；取消选择返回 null。
  final Future<Uint8List?> Function()? pickExpression;
  final ValueChanged<CharacterCard>? onSaved;
  @override
  State<CharacterEditorPage> createState() => _CharacterEditorPageState();
}

class _CharacterEditorPageState extends State<CharacterEditorPage> {
  final _form = GlobalKey<FormState>();
  late final _draft = CharacterEditorViewModel(
    widget.repository,
    widget.character,
    pickPortrait: widget.pickPortrait,
    pickExpression: widget.pickExpression,
  );

  @override
  void initState() {
    super.initState();
    _draft.loadExpressions();
  }
  @override
  void dispose() { _draft.dispose(); super.dispose(); }
  Future<void> _save() async {
    if (_draft.saving || !validateAndReveal(context, _form.currentState!)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (await _draft.save() && mounted) {
      if (_draft.saved case final card?) widget.onSaved?.call(card);
      Navigator.of(context).pop(true);
    }
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _draft,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return DraftPageScaffold(
        title: switch (widget.character?.source) {
          null => s.text('新建角色', 'New Character'),
          TestCharacterSource.builtIn => s.text('创建副本', 'Duplicate Character'),
          _ => s.text('编辑角色', 'Edit Character'),
        },
        changes: _draft,
        hasChanges: () => _draft.hasChanges,
        busy: _draft.saving,
        error: _draft.error == null ? null : _localizeSaveError(s, _draft.error!),
        onSave: _save,
        body: ExcludeFocus(
          excluding: _draft.saving,
          child: Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: FormScrollView(children: [CharacterCardFields(draft: _draft)]),
          ),
        ),
      );
    },
  );

  String _localizeSaveError(NyxStrings s, String error) => switch (error) {
    '角色卡已更改。请重新打开后编辑。' => s.text(
      error,
      'Character card has changed. Reopen it to edit.',
    ),
    '该角色卡为只读。' => s.text(error, 'This character card is read-only.'),
    '角色卡字段无效或内容超出限制。' => s.text(
      error,
      'Character card fields are invalid or exceed limits.',
    ),
    '无法读取原始角色卡。' => s.text(error, 'Could not read the original character card.'),
    '无法保存角色卡，草稿仍保留。' => s.text(
      error,
      'Could not save the character card. Your draft is preserved.',
    ),
    _ => error,
  };
}
