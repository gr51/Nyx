// 领域异常向插件 RPC 桥接映射安全错误码的通用契约，避免插件桥反向依赖各业务异常类。
abstract interface class PluginRpcError implements Exception {
  String get pluginRpcErrorCode;
}
