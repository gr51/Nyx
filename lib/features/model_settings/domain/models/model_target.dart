// 区分直接模型与本地路由目标，避免把远端 group 标识误认为本地组。
import 'model_reference.dart';

sealed class ModelTarget {
  const ModelTarget();
}

final class DirectModelTarget extends ModelTarget {
  const DirectModelTarget(this.reference);
  final ModelReference reference;
  @override
  bool operator ==(Object other) =>
      other is DirectModelTarget && reference == other.reference;
  @override
  int get hashCode => Object.hash(DirectModelTarget, reference);
}

final class RoutingModelTarget extends ModelTarget {
  const RoutingModelTarget(this.groupId);
  final String groupId;
  @override
  bool operator ==(Object other) =>
      other is RoutingModelTarget && groupId == other.groupId;
  @override
  int get hashCode => Object.hash(RoutingModelTarget, groupId);
}
