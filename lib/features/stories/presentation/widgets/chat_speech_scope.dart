// 为一个会话持有系统朗读，向消息气泡与长按菜单提供朗读控制、整段会话内容和宏上下文。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/domain/models/macro_context.dart';

import '../../data/services/flutter_tts_speech_engine.dart';
import '../../domain/services/chat_tts_service.dart';
import '../view_models/chat_speech_controller.dart';

/// 朗读控制、整段会话朗读内容与当前会话宏上下文。
typedef ChatSpeechHandle = ({
  ChatSpeechController controller,
  List<ChatSpeechItem> Function() conversation,
  MacroContext? Function() macros,
});

/// 随会话视图创建和销毁朗读；离开会话即停止朗读。
class ChatSpeechHost extends StatefulWidget {
  const ChatSpeechHost({
    super.key,
    required this.conversation,
    required this.macros,
    required this.child,
  });

  final List<ChatSpeechItem> Function() conversation;
  final MacroContext? Function() macros;
  final Widget child;

  @override
  State<ChatSpeechHost> createState() => _ChatSpeechHostState();
}

class _ChatSpeechHostState extends State<ChatSpeechHost> {
  late final _controller = ChatSpeechController(
    ChatTtsService(FlutterTtsSpeechEngine()),
    onError: (message) {
      if (mounted) showNyxNotice(context, message, isError: true);
    },
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ChatSpeechScope(
    controller: _controller,
    conversation: () => widget.conversation(),
    macros: () => widget.macros(),
    child: widget.child,
  );
}

class _ChatSpeechScope extends InheritedNotifier<ChatSpeechController> {
  const _ChatSpeechScope({
    required ChatSpeechController controller,
    required this.conversation,
    required this.macros,
    required super.child,
  }) : super(notifier: controller);

  final List<ChatSpeechItem> Function() conversation;
  final MacroContext? Function() macros;

  ChatSpeechHandle get handle =>
      (controller: notifier!, conversation: conversation, macros: macros);
}

abstract final class ChatSpeechScope {
  /// 订阅朗读状态，状态变化时重建调用方。
  static ChatSpeechHandle? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ChatSpeechScope>()?.handle;

  /// 只读取一次，用于点击回调和弹层。
  static ChatSpeechHandle? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_ChatSpeechScope>()?.handle;
}
