// 定义变量宏的名称、参数数目和同步接口，不依赖会话或存储实现。
const readOnlyVariableMacroArguments = <String, int>{
  'getvar': 1,
  'getglobalvar': 1,
  'get_chat_variable': 1,
  'get_global_variable': 1,
  'get_character_variable': 1,
  'get_message_variable': 1,
};

const variableMacroArgumentCounts = <String, int>{
  ...readOnlyVariableMacroArguments,
  'setvar': 2,
  'setglobalvar': 2,
  'addvar': 2,
  'addglobalvar': 2,
  'incvar': 1,
  'decvar': 1,
  'incglobalvar': 1,
  'decglobalvar': 1,
};

abstract interface class MacroVariableResolver {
  /// Arguments have already been expanded once. Null preserves the original
  /// macro (unsupported access, invalid syntax, or a read-only write attempt).
  /// Validation/storage failures must propagate rather than appear successful.
  String? resolve(String name, List<String> arguments);
}
