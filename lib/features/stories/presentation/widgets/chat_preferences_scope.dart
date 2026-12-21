// 向聊天子树下发沉浸模式与高影响操作二次确认偏好，未包裹时沿用默认值。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

/// 聊天界面交互偏好；由 MaterialApp 之下统一提供。
class ChatPreferencesScope extends InheritedWidget {
  const ChatPreferencesScope({
    super.key,
    required this.immersiveMode,
    required this.confirmations,
    this.characterExpressions = defaultCharacterExpressions,
    required super.child,
  });

  final bool immersiveMode;
  final bool characterExpressions;
  final ChatConfirmationSettings confirmations;

  static ({bool immersiveMode, ChatConfirmationSettings confirmations}) of(
    BuildContext context,
  ) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ChatPreferencesScope>();
    return (
      immersiveMode: scope?.immersiveMode ?? defaultImmersiveMode,
      confirmations: scope?.confirmations ?? defaultChatConfirmations,
    );
  }

  static ChatConfirmationSettings confirmationsOf(BuildContext context) =>
      of(context).confirmations;

  static bool immersiveModeOf(BuildContext context) =>
      of(context).immersiveMode;

  static bool characterExpressionsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatPreferencesScope>()
          ?.characterExpressions ?? defaultCharacterExpressions;

  @override
  bool updateShouldNotify(ChatPreferencesScope oldWidget) =>
      immersiveMode != oldWidget.immersiveMode ||
      characterExpressions != oldWidget.characterExpressions ||
      confirmations != oldWidget.confirmations;
}
