// 保存会话轮询游标和回合路由出处，仅包含非凭据身份与有限结果。
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import 'chat_failure.dart';

/// One bounded, modulo cursor for each still-existing group definition.
final class ChatRoutingCursor {
  const ChatRoutingCursor({
    required this.groupId,
    required this.groupVersion,
    required this.nextIndex,
  });

  final String groupId;
  final int groupVersion;
  final int nextIndex;
}

enum ChatRouteResult {
  pending,
  complete,
  failed,
  stopped,
  interrupted,
  truncated,
}

final class ChatRouteAttempt {
  const ChatRouteAttempt({
    required this.reference,
    required this.result,
    this.failure,
  });

  final ModelReference reference;
  final ChatRouteResult result;
  final ChatFailure? failure;
}

final class ChatTurnRouting {
  ChatTurnRouting({
    required this.target,
    required this.strategy,
    this.groupVersion,
    this.rotationIndex,
    List<ChatRouteAttempt> attempts = const [],
  }) : attempts = List.unmodifiable(attempts);

  factory ChatTurnRouting.fromPlan(ModelExecutionPlan plan) => ChatTurnRouting(
    target: plan.target,
    strategy: plan.strategy,
    groupVersion: plan.groupVersion,
    rotationIndex: plan.rotationIndex,
  );

  final ModelTarget target;
  final ModelRoutingStrategy strategy;
  final int? groupVersion;
  final int? rotationIndex;
  final List<ChatRouteAttempt> attempts;

  ChatTurnRouting withAttempts(List<ChatRouteAttempt> value) => ChatTurnRouting(
    target: target,
    strategy: strategy,
    groupVersion: groupVersion,
    rotationIndex: rotationIndex,
    attempts: value,
  );

  ChatTurnRouting stopPending() => withAttempts([
    for (final attempt in attempts)
      if (attempt.result == ChatRouteResult.pending)
        ChatRouteAttempt(
          reference: attempt.reference,
          result: ChatRouteResult.stopped,
        )
      else
        attempt,
  ]);

  ChatTurnRouting recoverInterrupted() => withAttempts([
    for (final attempt in attempts)
      if (attempt.result == ChatRouteResult.pending)
        ChatRouteAttempt(
          reference: attempt.reference,
          result: ChatRouteResult.interrupted,
          failure: const ChatFailure(ChatFailureKind.interrupted),
        )
      else
        attempt,
  ]);

  @override
  String toString() => 'ChatTurnRouting(<redacted>)';
}
