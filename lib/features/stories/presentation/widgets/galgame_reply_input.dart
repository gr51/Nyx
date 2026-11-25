// 提供舞台模式的回复输入，加载会话期间禁用编辑和提交。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class GalgameReplyInput extends StatelessWidget {
  const GalgameReplyInput({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onSend,
    this.onSubmit,
    this.inputEnabled = true,
    this.editor,
    this.onExpand,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final bool inputEnabled;
  final Widget? editor;
  final VoidCallback? onExpand;

  bool get _canSend => inputEnabled && (onSubmit != null || onSend != null);

  void _submit() {
    final text = controller.text.trim();
    if (text.isEmpty || !_canSend) return;
    if (onSubmit != null) {
      onSubmit!(text);
    } else {
      onSend!(text);
      controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: editor ?? Semantics(
          label: '消息',
          child: TextField(
            controller: controller,
            enabled: inputEnabled,
            focusNode: focusNode,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: '输入你的台词或动作…',
              fillColor: context.nyx.surface.withValues(alpha: 0.94),
            ),
          ),
        ),
      ),
      if (onExpand != null)
        TextFieldTapRegion(
          child: IconButton(
            tooltip: '展开草稿编辑器',
            onPressed: inputEnabled ? onExpand : null,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.open_in_full_rounded, size: 18),
          ),
        ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, child) => IconButton.filled(
          tooltip: _canSend ? '发送' : '发送（暂不可用）',
          onPressed: _canSend && value.text.trim().isNotEmpty ? _submit : null,
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
        ),
      ),
    ],
  );
}
