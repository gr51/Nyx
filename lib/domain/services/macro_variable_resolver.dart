// 定义宏展开器同步访问变量的窄接口，不依赖会话或存储实现。
abstract interface class MacroVariableResolver {
  /// Arguments have already been expanded once. Null preserves the original
  /// macro (unsupported access, invalid syntax, or a read-only write attempt).
  /// Validation/storage failures must propagate rather than appear successful.
  String? resolve(String name, List<String> arguments);
}
