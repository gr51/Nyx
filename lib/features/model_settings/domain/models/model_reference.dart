// 以供应商身份和完整模型标识定位模型，不解析上游标识中的路径。
final class ModelReference {
  const ModelReference({required this.providerId, required this.modelId});

  final String providerId;
  final String modelId;

  @override
  bool operator ==(Object other) =>
      other is ModelReference &&
      providerId == other.providerId &&
      modelId == other.modelId;
  @override
  int get hashCode => Object.hash(providerId, modelId);
  @override
  String toString() => 'ModelReference(<redacted>)';
}
