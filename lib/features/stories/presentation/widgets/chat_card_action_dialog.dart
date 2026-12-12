// 由原生会话确认卡片提案，用户可编辑回复或明确选择续写后再使用模型。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_action.dart';

Future<String?> confirmChatCardAction(
  BuildContext context,
  SandboxAction action,
) => showDialog<String>(
  context: context,
  builder: (context) {
    final s = NyxStrings.of(context);
    return action.kind == SandboxActionKind.continueReply
        ? AlertDialog(
            title: Text(s.text('续写当前回复？', 'Continue current reply?')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, ''),
                child: Text(s.text('续写', 'Continue')),
              ),
            ],
          )
        : _CardReplyDialog(text: action.text!);
  },
);

class _CardReplyDialog extends StatefulWidget {
  const _CardReplyDialog({required this.text});

  final String text;

  @override
  State<_CardReplyDialog> createState() => _CardReplyDialogState();
}

class _CardReplyDialogState extends State<_CardReplyDialog> {
  late final _reply = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('卡片回复', 'Card reply')),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _reply,
          keyboardType: TextInputType.multiline,
          minLines: 2,
          maxLines: 6,
          maxLength: compatibilityReplyTextLimit,
          decoration: InputDecoration(
            labelText: s.text('发给角色', 'Send to character'),
            counterText: '',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _reply,
          builder: (context, value, _) {
            final text = value.text.trim();
            return FilledButton(
              onPressed: text.isEmpty || text.contains('\u0000')
                  ? null
                  : () => Navigator.pop(context, text),
              child: Text(s.text('发送', 'Send')),
            );
          },
        ),
      ],
    );
  }
}
