// 由原生会话确认卡片提案，用户可编辑回复或明确选择续写后再使用模型。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/script_sandbox/compatibility_action.dart';

Future<String?> confirmChatCardAction(
  BuildContext context,
  CompatibilityAction action,
) => showDialog<String>(
  context: context,
  builder: (context) => action.kind == CompatibilityActionKind.continueReply
      ? AlertDialog(
          title: const Text('续写当前回复？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('续写'),
            ),
          ],
        )
      : _CardReplyDialog(text: action.text!),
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
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('卡片回复'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _reply,
        keyboardType: TextInputType.multiline,
        minLines: 2,
        maxLines: 6,
        maxLength: compatibilityReplyTextLimit,
        decoration: const InputDecoration(labelText: '发给角色', counterText: ''),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _reply,
        builder: (context, value, _) {
          final text = value.text.trim();
          return FilledButton(
            onPressed: text.isEmpty || text.contains('\u0000')
                ? null
                : () => Navigator.pop(context, text),
            child: const Text('发送'),
          );
        },
      ),
    ],
  );
}
