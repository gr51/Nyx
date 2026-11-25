// 在紧凑、舞台和展开输入间复用同一个编辑节点，保留选区和输入法组合状态。
import 'package:material_ui/material_ui.dart';

class ChatDraftField extends StatelessWidget {
  const ChatDraftField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    this.expanded = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '消息',
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        minLines: expanded ? null : 1,
        maxLines: expanded ? null : 4,
        expands: expanded,
        textAlignVertical: expanded
            ? TextAlignVertical.top
            : TextAlignVertical.center,
        onTapOutside: (_) => focusNode.unfocus(),
        decoration: InputDecoration(
          hintText: '输入对话或 *动作*…',
          hintStyle: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
            fontSize: expanded ? 16 : 14,
          ),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(
            horizontal: expanded ? 16 : 8,
            vertical: expanded ? 12 : 8,
          ),
          isDense: true,
        ),
        style: theme.textTheme.bodyMedium?.copyWith(
          fontSize: expanded ? 16 : 14,
          height: 1.45,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}
