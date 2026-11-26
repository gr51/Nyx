// 定义宿主授予生成桥的会话、目标轮与冻结路由；这些对象不进入 RPC。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

import 'kernel_host_bridge.dart';

/// Each grant is tied to one renderer incarnation and one target turn.
/// The host must revoke the grant on navigation, session/turn changes or loss
/// of permission, even when the new session happens to reuse the same IDs.
/// Revoke the JS installation and dispose its adapter at the same transition;
/// isCurrent alone cannot wake a pending flush or an unresponsive transport.
final class KernelGenerationScope {
  KernelGenerationScope({
    required this.sessionId,
    required this.frameId,
    required this.epoch,
    required this.capability,
    required this.targetTurnId,
  });

  final String sessionId;
  final String frameId;
  final int epoch;
  final Object capability;
  final String targetTurnId;

  @override
  String toString() => 'KernelGenerationScope(<redacted>)';
}

abstract interface class KernelGenerationHost {
  /// Match the entire immutable grant against current host authority.
  bool isCurrent(KernelGenerationScope scope);

  /// Called only after the write barrier succeeds. Resolve a trusted route for
  /// this exact revision or return null; never choose a fallback on behalf of
  /// an unauthorized script. Check the lease, grant and revision again after
  /// asynchronous preparation. When [includeHistory] is false, do not read or
  /// assemble session/preset history and return an empty message list.
  /// true supplies the already assembled preset/session request. It is NOT
  /// the upstream chat_history builtin: that requires a separate host API.
  Future<KernelGenerationInput?> resolveGeneration({
    required KernelGenerationScope scope,
    required int revision,
    required bool includeHistory,
    required KernelWriteLease lease,
  });
}

final class KernelGenerationInput {
  KernelGenerationInput({
    required this.revision,
    required ModelExecutionPlan plan,
    required List<ChatMessage> messages,
    this.sampling = const SamplingParameters(),
  }) : plan = _freezePlan(plan),
       messages = List.unmodifiable(messages);

  final int revision;
  final ModelExecutionPlan plan;
  final List<ChatMessage> messages;
  final SamplingParameters sampling;

  @override
  String toString() => 'KernelGenerationInput(<redacted>)';
}

ModelExecutionPlan _freezePlan(ModelExecutionPlan plan) => ModelExecutionPlan(
  target: plan.target,
  strategy: plan.strategy,
  candidates: [
    for (final candidate in plan.candidates)
      ModelExecutionCandidate(
        reference: candidate.reference,
        connection: ModelConnectionValidation.normalize(candidate.connection),
      ),
  ],
  groupVersion: plan.groupVersion,
  rotationIndex: plan.rotationIndex,
  timeout: plan.timeout,
);
