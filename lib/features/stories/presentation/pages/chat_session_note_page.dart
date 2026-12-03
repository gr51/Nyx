// 组装当前会话作者备注草稿表单，取消和返回不写共享设置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => DraftPageScaffold(
      title: '作者注释',
      changes: _model,
      hasChanges: () => _model.hasChanges,
      busy: _model.saving,
      saveEnabled: widget.canSave,
      saveLabel: _model.saving ? '保存中…' : '保存',
      error: _model.error,
      onSave: _save,
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(20),
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            minTileHeight: kMinInteractiveDimension,
            title: const Text('每次请求注入作者注释'),
            value: _model.enabled,
            onChanged: _model.saving
                ? null
                : (value) => _model.update(enabled: value),
          ),
          const SizedBox(height: 8),
          const NyxFieldLabel('注释内容'),
          TextField(
            controller: _text,
            minLines: 3,
            maxLines: 7,
            enabled: !_model.saving,
            maxLength: ChatSessionNote.maxTextLength,
            onChanged: (value) => _model.update(text: value),
            decoration: const InputDecoration(
              hintText: '剧情提醒、文风或人称要求',
              hintMaxLines: 3,
              counterText: '',
            ),
          ),
          const SizedBox(height: 16),
          const NyxFieldLabel('发送身份'),
          LayoutBuilder(
            builder: (context, constraints) => SegmentedButton<PromptRole>(
              direction:
                  constraints.maxWidth <
                      240 * MediaQuery.textScalerOf(context).scale(14) / 14
                  ? Axis.vertical
                  : Axis.horizontal,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: PromptRole.system, label: Text('系统')),
                ButtonSegment(value: PromptRole.user, label: Text('用户')),
                ButtonSegment(value: PromptRole.assistant, label: Text('角色')),
              ],
              selected: {_model.role},
              onSelectionChanged: _model.saving
                  ? null
                  : (values) => _model.update(role: values.single),
            ),
          ),
          const SizedBox(height: 16),
          const NyxFieldLabel('注入深度'),
          TextField(
            controller: _depth,
            enabled: !_model.saving,
            keyboardType: TextInputType.number,
            onChanged: (value) => _model.update(depth: value),
            decoration: const InputDecoration(
              hintText: '0',
              helperText: '0 为历史末尾，包含本次用户输入',
              helperMaxLines: 6,
            ),
          ),
        ],
      ),
    ),
  );
}
