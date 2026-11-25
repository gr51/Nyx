// 组装当前会话作者备注草稿表单，取消和返回不写共享设置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import '../../domain/models/chat_session_note.dart';
import '../view_models/chat_session_note_view_model.dart';

class ChatSessionNotePage extends StatefulWidget {
  const ChatSessionNotePage({super.key, required this.initial,
    required this.onSave, required this.canSave});
  final ChatSessionNote initial;
  final Future<String?> Function(ChatSessionNote) onSave;
  final bool canSave;
  @override
  State<ChatSessionNotePage> createState() => _ChatSessionNotePageState();
}

class _ChatSessionNotePageState extends State<ChatSessionNotePage> {
  late final _model = ChatSessionNoteViewModel(widget.initial);
  late final _text = TextEditingController(text: widget.initial.text);
  late final _depth = TextEditingController(text: '${widget.initial.depth}');

  Future<void> _save() async {
    if (!widget.canSave) return;
    if (await _model.save(widget.onSave) && mounted) Navigator.pop(context);
  }

  @override
  void dispose() { _text.dispose(); _depth.dispose(); _model.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => DraftPageScaffold(
      title: '会话备注', changes: _model, hasChanges: () => _model.hasChanges,
      busy: _model.saving, error: _model.error,
      onSave: _save,
      body: ListView(padding: const EdgeInsets.all(20), children: [
        SwitchListTile.adaptive(contentPadding: EdgeInsets.zero,
          title: const Text('每次请求注入备注'), value: _model.enabled,
          onChanged: _model.saving ? null : (value) => _model.update(enabled: value)),
        TextField(controller: _text, minLines: 5, maxLines: 12,
          enabled: !_model.saving, maxLength: ChatSessionNote.maxTextLength,
          onChanged: (value) => _model.update(text: value),
          decoration: const InputDecoration(labelText: '作者备注')),
        const SizedBox(height: 16),
        PromptRoleSelector(role: _model.role,
          onChanged: (value) => _model.update(role: value)),
        const SizedBox(height: 16),
        TextField(controller: _depth, enabled: !_model.saving,
          keyboardType: TextInputType.number,
          onChanged: (value) => _model.update(depth: value),
          decoration: const InputDecoration(labelText: '注入深度',
            helperText: '0为历史末尾，包含本次用户输入')),
      ]),
    ),
  );
}
