// 仅声明脚本和扩展实例的同步隔离接口，由运行时宿主实现生命周期，不提供伪持久化。
/// The host keeps script and extension namespaces separate, validates IDs with
/// VariableAddress.validateId and values with VariableValues. All calls are
/// synchronous and runtime-only; disposing an instance discards its data.
abstract interface class RuntimeVariablePort {
  Map<String, Object?> readScript(String instanceId);
  bool replaceScript(String instanceId, Map<String, Object?> values);
  Map<String, Object?> readExtension(String instanceId);
  bool replaceExtension(String instanceId, Map<String, Object?> values);
}
