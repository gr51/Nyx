// 使用独立输入框编辑消息原文，取消不改会话，保存失败沿用会话重试入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/chat_message_part.dart';
import '../view_models/chat_message_edit.dart';

class ChatMessageEditor extends StatefulWidget {
  const ChatMessageEditor({
    super.key,
    required this.edit,
    required this.onSave,
  });

  final ChatMessageEdit edit;
  final Future<ChatMessageEditResult> Function(String) onSave;

  @override
  State<ChatMessageEditor> createState() => _ChatMessageEditorState();
}

class _ChatMessageEditorState extends State<ChatMessageEditor> {
  late final _text = TextEditingController(text: widget.edit.original);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.onSave(_text.text);
    if (!mounted) return;
    switch (result) {
      case ChatMessageEditResult.saved:
      case ChatMessageEditResult.unchanged:
      case ChatMessageEditResult.saveFailed:
        setState(() => _saving = false);
        Navigator.pop(context, result);
      case ChatMessageEditResult.invalid:
      case ChatMessageEditResult.stale:
      case ChatMessageEditResult.regexFailed:
        setState(() {
          final s = NyxStrings.of(context);
          _saving = false;
          _error = switch (result) {
            ChatMessageEditResult.invalid => s.text(
              '正文不能为空、过长或包含无效字符',
              'Message cannot be empty, too long, or contain invalid characters',
            ),
            ChatMessageEditResult.stale => s.text(
              '消息已变化，请关闭后重新编辑',
              'Message changed. Close and edit again',
            ),
            _ => s.text(
              '正则处理失败，请检查会话规则后重试',
              'Regex processing failed. Check session rules and try again',
            ),
          };
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(s.text('编辑消息', 'Edit message')),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: TextField(
            key: const Key('chat-message-edit-text'),
            controller: _text,
            autofocus: true,
            enabled: !_saving,
            minLines: 3,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            maxLength: ChatMessageLimits.forPart(widget.edit.part),
            decoration: InputDecoration(
              labelText: s.text('消息正文', 'Message content'),
              errorText: _error,
              errorMaxLines: 3,
              counterText: '',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          TextButton(
            key: const Key('chat-message-edit-save'),
            onPressed: _saving ? null : _save,
            child: Text(s.save),
          ),
        ],
      ),
    );
  }
}
