// 向聊天输入框下发回车键行为设置，并提供与之对应的输入动作配置。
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
});

ChatSendKeyBehavior chatSendKeyBehavior(
  BuildContext context,
  VoidCallback? onSend,
) {
  if (ChatSendKeyScope.of(context) != ChatSendKey.enter || onSend == null) {
    return (
      action: TextInputAction.newline,
      onSubmitted: null,
      onEditingComplete: null,
    );
  }
  return (
    action: TextInputAction.send,
    onSubmitted: (_) => onSend(),
    onEditingComplete: () {},
  );
}
