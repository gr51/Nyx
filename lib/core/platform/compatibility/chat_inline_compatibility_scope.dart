import 'package:flutter/material.dart';

class ChatInlineCompatibilityScope extends InheritedWidget {
  const ChatInlineCompatibilityScope({
    super.key,
    required super.child,
    required this.cardFor,
  });

  final Widget? Function(Object key) cardFor;

  static ChatInlineCompatibilityScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ChatInlineCompatibilityScope>();
  }

  @override
  bool updateShouldNotify(ChatInlineCompatibilityScope oldWidget) => cardFor != oldWidget.cardFor;
}
