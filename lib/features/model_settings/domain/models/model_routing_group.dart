// 定义独立路由组的有序模型成员、执行策略和稳定定义版本。
import 'model_reference.dart';

enum ModelRoutingStrategy { manual, roundRobin, ordered }

final class ModelRoutingGroup {
  ModelRoutingGroup({
    required this.id,
    required this.name,
    required List<ModelReference> members,
    this.strategy = ModelRoutingStrategy.manual,
    this.picked,
    this.maxAttempts = 1,
    this.version = 1,
  }) : members = List.unmodifiable(members);

  final String id;
  final String name;
  final List<ModelReference> members;
  final ModelRoutingStrategy strategy;
  final ModelReference? picked;
  final int maxAttempts;
  final int version;

  bool sameRouting(ModelRoutingGroup other) {
    if (strategy != other.strategy ||
        picked != other.picked ||
        maxAttempts != other.maxAttempts ||
        members.length != other.members.length) {
      return false;
    }
    for (var i = 0; i < members.length; i++) {
      if (members[i] != other.members[i]) return false;
    }
    return true;
  }

  ModelRoutingGroup withVersion(int value) => ModelRoutingGroup(
    id: id,
    name: name,
    members: members,
    strategy: strategy,
    picked: picked,
    maxAttempts: maxAttempts,
    version: value,
  );
}
