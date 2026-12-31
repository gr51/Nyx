// 解析实际模型候选并冻结精确世界书分词绑定，轮询索引由已保存的会话分配。
import '../models/model_configuration.dart';
import '../models/model_configuration_failure.dart';
import '../models/model_execution_plan.dart';
import '../models/model_reference.dart';
import '../models/model_routing_group.dart';
import '../models/model_target.dart';
import 'model_configuration_validation.dart';
import 'model_worldbook_tokenizers.dart';

abstract final class ModelRoutePlanner {
  static ModelExecutionPlan? resolve(
    ModelConfiguration config, {
    int rotationIndex = 0,
    ModelWorldbookTokenizers worldbookTokenizers =
        const ModelWorldbookTokenizers.unsupported(),
  }) {
    ModelConfigurationValidation.check(config);
    final target = config.currentTarget;
    if (target == null) return null;
    ModelExecutionCandidate candidate(ModelReference ref) {
      final connection = config.connection(ref);
      if (connection == null) {
        throw const ModelConfigurationFailure(
          ModelConfigurationFailureKind.referenced,
        );
      }
      return ModelExecutionCandidate(
        reference: ref,
        connection: connection,
        tokenizerBinding: worldbookTokenizers.resolve(
          reference: ref,
          connection: connection,
        ),
      );
    }

    if (target case DirectModelTarget(:final reference)) {
      return ModelExecutionPlan(
        target: target,
        strategy: ModelRoutingStrategy.manual,
        candidates: [candidate(reference)],
      );
    }
    final group = config.group((target as RoutingModelTarget).groupId);
    if (group == null || group.members.isEmpty || rotationIndex < 0) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.invalid,
      );
    }
    final members = switch (group.strategy) {
      ModelRoutingStrategy.manual => [group.picked!],
      ModelRoutingStrategy.roundRobin => [
        group.members[rotationIndex % group.members.length],
      ],
      ModelRoutingStrategy.ordered =>
        group.members.take(group.maxAttempts).toList(),
    };
    return ModelExecutionPlan(
      target: target,
      strategy: group.strategy,
      candidates: members.map(candidate).toList(),
      groupVersion: group.version,
      rotationIndex: group.strategy == ModelRoutingStrategy.roundRobin
          ? rotationIndex
          : null,
    );
  }
}
