// 在弹窗里编辑一条快捷短语：名称、动作名称与插入的文字；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_form.dart';
import 'macro_insertion_button.dart';

class QuickPhraseEditor extends StatefulWidget {
  const QuickPhraseEditor({super.key, required this.onSave, this.phrase});

  /// The phrase to change, or null to start a new one.
  final QuickPhrase? phrase;

  /// Stores the phrase. Returns null on success, otherwise the reason to
  /// show; the dialog then stays open with the draft intact.
  final Future<String?> Function(QuickPhrase phrase) onSave;

  @override
  State<QuickPhraseEditor> createState() => _QuickPhraseEditorState();
}

class _QuickPhraseEditorState extends State<QuickPhraseEditor> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.phrase?.id ?? newOpaqueId();
  late final _name = TextEditingController(text: widget.phrase?.name);
  late final _action = TextEditingController(text: widget.phrase?.actionName);
  late final _text = TextEditingController(text: widget.phrase?.text);
  final _textFocus = FocusNode();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _action.dispose();
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      error = await widget.onSave(
        QuickPhrase(
          id: _id,
          name: _name.text.trim(),
          actionName: _action.text == widget.phrase?.actionName
              ? widget.phrase!.actionName
              : _action.text.trim(),
          text: _text.text,
          revision: widget.phrase?.revision ?? 0,
        ),
      );
    } catch (_) {
      error = mounted
          ? NyxStrings.tr(context, '无法保存资源，草稿已保留。', 'Unable to save resource. Your draft was kept.')
          : '无法保存资源，草稿已保留。';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
    });
    if (error == null) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ResourceFormDialog(
      title: widget.phrase == null
          ? s.text('新建快捷短语', 'New Quick Phrase')
          : s.text('编辑快捷短语', 'Edit Quick Phrase'),
      formKey: _form,
      onSave: _save,
      busy: _saving,
      error: _error,
      fields: [
        ResourceTextField(
          controller: _name,
          label: s.text('名称', 'Name'),
          max: ResourceCatalogLimits.name,
          labelOnly: true,
        ),
        ResourceTextField(
          controller: _action,
          label: s.text('动作名称', 'Action Name'),
          max: ResourceCatalogLimits.name,
          labelOnly: true,
        ),
        ResourceTextField(
          controller: _text,
          focusNode: _textFocus,
          label: s.text('插入文字', 'Text to Insert'),
          max: ResourceCatalogLimits.phrase,
          lines: 5,
        ),
        MacroInsertionButton(
          controller: _text,
          focusNode: _textFocus,
          maxLength: ResourceCatalogLimits.phrase,
          enabled: !_saving,
        ),
      ],
    );
  }
}
