// 在紧凑、舞台和展开输入间复用同一个编辑节点，保留选区和输入法组合状态，并按发送键设置处理回车。
import 'package:material_ui/material_ui.dart';

import 'chat_send_key_scope.dart';

/// 紧凑输入默认随内容增高，用户拖动后由外层给定可填充的有限高度。
class ChatDraftLayout extends InheritedWidget {
  const ChatDraftLayout({
    super.key,
    required this.fillHeight,
    required super.child,
  });

  final bool fillHeight;

  static bool fillsHeightOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ChatDraftLayout>()
          ?.fillHeight ??
      false;

  @override
  bool updateShouldNotify(ChatDraftLayout oldWidget) =>
      fillHeight != oldWidget.fillHeight;
}

class ChatDraftField extends StatelessWidget {
  const ChatDraftField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    this.expanded = false,
    this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool expanded;

  /// 设置为回车发送时由回车键触发；为空时回车始终换行。
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fillHeight = expanded || ChatDraftLayout.fillsHeightOf(context);
    final sendKey = chatSendKeyBehavior(context, onSend, controller);
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      keyboardType: TextInputType.multiline,
      textInputAction: sendKey.action,
      onSubmitted: sendKey.onSubmitted,
      onEditingComplete: sendKey.onEditingComplete,
      minLines: fillHeight ? null : 1,
      maxLines: fillHeight ? null : 4,
      expands: fillHeight,
      textAlignVertical: fillHeight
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
        disabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        contentPadding: EdgeInsets.symmetric(
          horizontal: expanded ? 16 : 8,
          vertical: expanded ? 12 : (fillHeight ? 10 : 8),
        ),
        isDense: true,
      ),
      style: theme.textTheme.bodyMedium?.copyWith(
        fontSize: expanded ? 16 : 14,
        height: 1.45,
        color: theme.colorScheme.onSurface,
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: sendKey.onKeyEvent,
      child: Semantics(
        label: '消息',
        child: fillHeight
            ? field
            : ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: Align(alignment: Alignment.centerLeft, child: field),
              ),
      ),
    );
  }
}
