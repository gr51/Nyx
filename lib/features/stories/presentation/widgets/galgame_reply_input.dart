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
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final bool inputEnabled;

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
        child: Semantics(
          label: '消息',
          child: TextField(
            controller: controller,
            enabled: inputEnabled,
            focusNode: focusNode,
            textInputAction: _canSend
                ? TextInputAction.send
                : TextInputAction.done,
            onSubmitted: _canSend ? (_) => _submit() : null,
            decoration: InputDecoration(
              hintText: '输入你的台词或动作…',
              fillColor: context.nyx.surface.withValues(alpha: 0.94),
            ),
          ),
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
