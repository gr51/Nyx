// 组装当前会话作者备注草稿表单，取消和返回不写共享设置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/chat_session_note.dart';
import '../view_models/chat_session_note_view_model.dart';

class ChatSessionNotePage extends StatefulWidget {
  const ChatSessionNotePage({
    super.key,
    required this.initial,
    required this.onSave,
    required this.canSave,
  });
  final ChatSessionNote initial;
  final Future<String?> Function(ChatSessionNote) onSave;

  /// 当前会话是否允许提交草稿。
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
  void dispose() {
    _text.dispose();
    _depth.dispose();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) => DraftPageScaffold(
        title: s.text('作者注释', "Author's note"),
        changes: _model,
        hasChanges: () => _model.hasChanges,
        busy: _model.saving,
        saveEnabled: widget.canSave,
        saveLabel: _model.saving ? s.text('保存中…', 'Saving...') : s.save,
        error: _model.error,
        onSave: _save,
        body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(20),
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              minTileHeight: kMinInteractiveDimension,
              title: Text(
                s.text('每次请求注入作者注释', "Inject author's note in every request"),
              ),
              value: _model.enabled,
              onChanged: _model.saving
                  ? null
                  : (value) => _model.update(enabled: value),
            ),
            const SizedBox(height: 8),
            NyxFieldLabel(s.text('注释内容', 'Note content')),
            TextField(
              controller: _text,
              minLines: 3,
              maxLines: 7,
              enabled: !_model.saving,
              maxLength: ChatSessionNote.maxTextLength,
              onChanged: (value) => _model.update(text: value),
              decoration: InputDecoration(
                hintText: s.text(
                  '剧情提醒、文风或人称要求',
                  'Plot reminders, writing style, or POV instructions',
                ),
                hintMaxLines: 3,
                counterText: '',
              ),
            ),
            const SizedBox(height: 16),
            NyxFieldLabel(s.text('发送身份', 'Sender role')),
            NyxSegmentedControl<PromptRole>(
              segments: [
                NyxSegment(
                  value: PromptRole.system,
                  label: s.text('系统', 'System'),
                ),
                NyxSegment(
                  value: PromptRole.user,
                  label: s.text('用户', 'User'),
                ),
                NyxSegment(
                  value: PromptRole.assistant,
                  label: s.text('角色', 'Character'),
                ),
              ],
              selected: _model.role,
              onChanged: _model.saving
                  ? null
                  : (role) => _model.update(role: role),
            ),
            const SizedBox(height: 16),
            NyxFieldLabel(s.text('注入深度', 'Injection depth')),
            TextField(
              controller: _depth,
              enabled: !_model.saving,
              keyboardType: TextInputType.number,
              onChanged: (value) => _model.update(depth: value),
              decoration: InputDecoration(
                hintText: '0',
                helperText: s.text(
                  '0 为历史末尾，包含本次用户输入',
                  '0 is at the end of history, including current user input',
                ),
                helperMaxLines: 6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
