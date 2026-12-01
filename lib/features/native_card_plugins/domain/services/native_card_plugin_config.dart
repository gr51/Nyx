// 按插件 ID 解析当前会话的卡片配置：宿主绑定优先，其次会话变量回退。
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart';

import 'native_card_json.dart';

/// 读取插件配置：宿主绑定优先，其次会话变量 [nativeCardPluginsVariable]。
/// 两处都同时接受插件 ID 与 [alias]（蓝图中的点分名称）作为键。
Future<Object?> readNativeCardPluginConfig(
  NyxPluginHostContext nyx, {
  required String alias,
}) async {
  final configs = NativeCardPluginConfigs.instance;
  final bound =
      configs.configFor(nyx.sessionId, nyx.pluginId) ??
      configs.configFor(nyx.sessionId, alias);
  if (bound != null) return bound;
  final scope = await nyx.variables.readScope(NyxVariableScope.chat);
  final plugins = readMap(scope[nativeCardPluginsVariable]);
  return plugins?[nyx.pluginId] ?? plugins?[alias];
}
