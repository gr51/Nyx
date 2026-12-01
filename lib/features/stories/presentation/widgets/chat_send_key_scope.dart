// 向聊天输入框下发回车键行为设置，并提供与之对应的输入动作配置。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

/// 应用在 MaterialApp 之下提供；未提供时回车换行。
class ChatSendKeyScope extends InheritedWidget {
  const ChatSendKeyScope({
    super.key,
    required this.sendKey,
    required super.child,
  });

  final ChatSendKey sendKey;

  static ChatSendKey of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatSendKeyScope>()?.sendKey ??
      defaultChatSendKey;

  @override
  bool updateShouldNotify(ChatSendKeyScope oldWidget) =>
      sendKey != oldWidget.sendKey;
}

/// 输入框按回车键设置的动作参数；回车发送时保留焦点以便连续输入。
typedef ChatSendKeyBehavior = ({
  TextInputAction action,
  ValueChanged<String>? onSubmitted,
  VoidCallback? onEditingComplete,
  FocusOnKeyEventCallback? onKeyEvent,
});

/// 回车发送模式下：硬件回车发送、Shift+Enter 换行、软键盘动作键为发送；
/// 输入法组字期间回车交给输入法上屏，不触发发送。
ChatSendKeyBehavior chatSendKeyBehavior(
  BuildContext context,
  VoidCallback? onSend,
  TextEditingController controller,
) {
  if (ChatSendKeyScope.of(context) != ChatSendKey.enter || onSend == null) {
    return (
      action: TextInputAction.newline,
      onSubmitted: null,
      onEditingComplete: null,
      onKeyEvent: null,
    );
  }
  bool composing() {
    final range = controller.value.composing;
    return range.isValid && !range.isCollapsed;
  }

  return (
    action: TextInputAction.send,
    onSubmitted: (_) {
      if (!composing()) onSend();
    },
    onEditingComplete: () {},
    onKeyEvent: (_, event) {
      final key = event.logicalKey;
      if (key != LogicalKeyboardKey.enter &&
          key != LogicalKeyboardKey.numpadEnter) {
        return KeyEventResult.ignored;
      }
      if (composing() || HardwareKeyboard.instance.isShiftPressed) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) onSend();
      return event is KeyUpEvent
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    },
  );
}
