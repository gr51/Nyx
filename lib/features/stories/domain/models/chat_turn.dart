// 定义具有稳定身份的用户回合与回复状态，支持停止和原位重试。
import 'chat_failure.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

enum ChatTurnStatus { generating, complete, failed, stopped, truncated }

/// One user submission and its reply, with stable identity across a retry.
final class ChatTurn {
  const ChatTurn({
    required this.id,
    required this.userText,
    this.assistantText = '',
    this.status = ChatTurnStatus.generating,
    this.failure,
    this.routing,
    this.resourcePins,
  });

  final String id;
  final String userText;
  final String assistantText;
  final ChatTurnStatus status;
  final ChatFailureKind? failure;
  final ChatTurnRouting? routing;
  final List<ChatResourcePin>? resourcePins;

  ChatTurn withText({String? userText, String? assistantText}) => ChatTurn(
    id: id,
    userText: userText ?? this.userText,
    assistantText: assistantText ?? this.assistantText,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
  );

  ChatTurn withRouting(ChatTurnRouting? value) => ChatTurn(
    id: id,
    userText: userText,
    assistantText: assistantText,
    status: status,
    failure: failure,
    routing: value,
    resourcePins: resourcePins,
  );

  ChatTurn withReply({
    required String text,
    required ChatTurnStatus status,
    ChatFailureKind? failure,
  }) => ChatTurn(
    id: id,
    userText: userText,
    assistantText: text,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
  );

  @override
  String toString() => 'ChatTurn($id, ${status.name}, <redacted>)';
}
