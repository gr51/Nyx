// 插件公开契约的唯一入口：SDK 门面、扩展注册、沙箱协议与清单模型。
// 插件相关代码只从这里取契约，不直接引用 domain 下的分散文件。
export '../domain/extensions/nyx_plugin_extensions.dart';
export '../domain/extensions/nyx_script_sandbox.dart';
export '../domain/models/bundled_plugin_catalog.dart';
export '../domain/models/plugin_abi_v2.dart';
export '../domain/models/plugin_capability.dart';
export '../domain/models/plugin_package.dart';
export '../domain/models/plugin_version.dart';
export '../domain/services/builtin_native_plugin_catalog.dart';
export '../domain/services/nyx_plugin_sdk.dart';
export '../domain/services/plugin_network_transport.dart';
