// 冻结一次发送的目标与具体连接候选，后续配置改动不重定向该请求。
import 'model_connection.dart';
import 'model_connection_validation.dart';
import 'model_reference.dart';
import 'model_routing_group.dart';
import 'model_target.dart';

final class ModelExecutionCandidate {
  const ModelExecutionCandidate({
    required this.reference,
    required this.connection,
  });
  final ModelReference reference;
  final ModelConnection connection;
  @override
  String toString() => 'ModelExecutionCandidate(<redacted>)';
}

final class ModelExecutionPlan {
  ModelExecutionPlan({
    required this.target,
    required this.strategy,
    required List<ModelExecutionCandidate> candidates,
    this.groupVersion,
    this.rotationIndex,
    this.timeout = const Duration(minutes: 30),
  }) : candidates = List.unmodifiable([
         for (final candidate in candidates)
           ModelExecutionCandidate(
             reference: candidate.reference,
             connection: ModelConnectionValidation.normalize(
               candidate.connection,
             ),
           ),
       ]);
  final ModelTarget target;
  final ModelRoutingStrategy strategy;
  final List<ModelExecutionCandidate> candidates;
  final int? groupVersion;
  final int? rotationIndex;

  /// Hard limit across every candidate. This must exceed the transport
  /// total timeout so the transport can report its more specific timeout first.
  final Duration timeout;

  @override
  String toString() => 'ModelExecutionPlan(<redacted>)';
}
