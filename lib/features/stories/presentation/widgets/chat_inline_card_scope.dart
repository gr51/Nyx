// 将当前会话的卡片视图绑定到唯一消息楼层，供原生消息与展示插件共用。
import 'package:material_ui/material_ui.dart';

class ChatInlineCompatibilityScope extends InheritedWidget {
  const ChatInlineCompatibilityScope({
    super.key,
    required this.messageKey,
    required this.card,
    required super.child,
  });

  final String? messageKey;
  final Widget? card;

  static ChatInlineCompatibilityScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatInlineCompatibilityScope>();

  Widget? cardFor(String key) => messageKey == key ? card : null;

  @override
  bool updateShouldNotify(ChatInlineCompatibilityScope oldWidget) =>
      messageKey != oldWidget.messageKey || !identical(card, oldWidget.card);
}
