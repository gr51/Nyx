// 定义具有稳定身份的回合，保留编辑正文、消息可见性和生成状态。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_message_visibility.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

enum ChatTurnStatus { generating, complete, failed, stopped, truncated }

final class ChatTurn {
  const ChatTurn({
    required this.id,
    required this.userText,
    this.assistantText = '',
    this.status = ChatTurnStatus.generating,
    this.failure,
    this.routing,
    this.resourcePins,
    this.sampling,
    this.userVisibility = ChatMessageVisibility.visible,
    this.assistantVisibility = ChatMessageVisibility.visible,
  });

  final String id;
  final String userText;
  final String assistantText;
  final ChatTurnStatus status;
  final ChatFailureKind? failure;
  final ChatTurnRouting? routing;
  final List<ChatResourcePin>? resourcePins;
  final SamplingParameters? sampling;
  final ChatMessageVisibility userVisibility;
  final ChatMessageVisibility assistantVisibility;

  ChatTurn withVisibility({
    ChatMessageVisibility? user,
    ChatMessageVisibility? assistant,
  }) => ChatTurn(
    id: id,
    userText: user == ChatMessageVisibility.deleted ? '' : userText,
    assistantText: assistant == ChatMessageVisibility.deleted ? '' : assistantText,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
    userVisibility: user ?? userVisibility,
    assistantVisibility: assistant ?? assistantVisibility,
  );

  ChatTurn withText({String? userText, String? assistantText}) => ChatTurn(
    id: id,
    userText: userVisibility == ChatMessageVisibility.deleted
        ? '' : userText ?? this.userText,
    assistantText: assistantVisibility == ChatMessageVisibility.deleted
        ? '' : assistantText ?? this.assistantText,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
    userVisibility: userVisibility,
    assistantVisibility: assistantVisibility,
  );

  ChatTurn withRouting(ChatTurnRouting? value) => ChatTurn(
    id: id,
    userText: userText,
    assistantText: assistantText,
    status: status,
    failure: failure,
    routing: value,
    resourcePins: resourcePins,
    sampling: sampling,
    userVisibility: userVisibility,
    assistantVisibility: assistantVisibility,
  );

  ChatTurn withReply({
    required String text,
    required ChatTurnStatus status,
    ChatFailureKind? failure,
  }) => ChatTurn(
    id: id,
    userText: userText,
    assistantText: assistantVisibility == ChatMessageVisibility.deleted ? '' : text,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
    userVisibility: userVisibility,
    assistantVisibility: assistantVisibility,
  );

  @override
  String toString() => 'ChatTurn($id, ${status.name}, <redacted>)';
}
