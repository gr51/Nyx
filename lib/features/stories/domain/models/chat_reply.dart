// 保存一条替代回复的正文、生成状态和冻结的路由、资源及采样。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

enum ChatTurnStatus { generating, complete, failed, stopped, truncated }

final class ChatReply {
  /// [resourcePins] is kept as given, so every copy of a reply shares one
  /// list. Callers hand over a list that nobody changes afterwards.
  const ChatReply({
    this.text = '',
    this.status = ChatTurnStatus.generating,
    this.failure,
    this.routing,
    this.resourcePins,
    this.sampling,
  });

  final String text;
  final ChatTurnStatus status;
  final ChatFailureKind? failure;
  final ChatTurnRouting? routing;
  final List<ChatResourcePin>? resourcePins;
  final SamplingParameters? sampling;

  ChatReply withText(String value) => ChatReply(
    text: value,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
  );

  ChatReply withRouting(ChatTurnRouting? value) => ChatReply(
    text: text,
    status: status,
    failure: failure,
    routing: value,
    resourcePins: resourcePins,
    sampling: sampling,
  );

  ChatReply withReply({
    required String text,
    required ChatTurnStatus status,
    ChatFailureKind? failure,
  }) => ChatReply(
    text: text,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
  );

  @override
  String toString() => 'ChatReply(${status.name}, <redacted>)';
}
