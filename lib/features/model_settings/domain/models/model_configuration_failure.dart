// 定义配置目录的脱敏校验、引用、冲突和存储失败，不携带凭据。
enum ModelConfigurationFailureKind {
  load,
  save,
  conflict,
  invalid,
  referenced,
  tooLarge,
}

final class ModelConfigurationFailure implements Exception {
  const ModelConfigurationFailure(this.kind);
  final ModelConfigurationFailureKind kind;
  @override
  String toString() => 'ModelConfigurationFailure(${kind.name})';
}
