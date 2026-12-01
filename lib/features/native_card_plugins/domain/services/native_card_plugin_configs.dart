// 按会话提供原生卡 L4 插件配置：宿主绑定卡片 native.plugins，未绑定时回落到会话变量。
import 'dart:async';

import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import 'native_card_json.dart';

/// 未经宿主绑定时，插件从该会话变量读取 `{插件ID: 配置}`。
const nativeCardPluginsVariable = 'nativeCardPlugins';

/// 会话级配置目录。宿主在打开会话时绑定当前卡片的 `card.native`，关闭时解绑。
final class NativeCardPluginConfigs {
  NativeCardPluginConfigs._();

  static final instance = NativeCardPluginConfigs._();

  final _bySession = <String, Map<String, Object?>>{};
  final _changes = StreamController<String>.broadcast();

  /// 发出配置变化的会话 ID。
  Stream<String> get changes => _changes.stream;

  /// [native] 为卡片的 `card.native`（或 `NyxCardNativeBlueprint.nativeExtras`），
  /// 读取其中的 `plugins` 对象。返回本次绑定，解绑时传回以免移除后来者的绑定。
  Object bind(String sessionId, Map<String, Object?> native) {
    final plugins = readMap(native['plugins']) ?? const <String, Object?>{};
    final binding = Map<String, Object?>.unmodifiable(plugins);
    _bySession[sessionId] = binding;
    _changes.add(sessionId);
    return binding;
  }

  /// 传入 [binding] 时只在它仍是该会话当前绑定时解绑。
  void unbind(String sessionId, [Object? binding]) {
    final current = _bySession[sessionId];
    if (current == null || (binding != null && !identical(current, binding))) {
      return;
    }
    _bySession.remove(sessionId);
    _changes.add(sessionId);
  }

  Object? configFor(String sessionId, String pluginId) =>
      _bySession[sessionId]?[pluginId];
}

/// 读取插件配置：宿主绑定优先，其次会话变量 [nativeCardPluginsVariable]。
/// 两处都同时接受插件 ID 与 [alias]（蓝图中的点分名称）作为键。
Future<Object?> readNativeCardPluginConfig(
  NyxPluginHostContext nyx, {
  required String alias,
}) async {
  final configs = NativeCardPluginConfigs.instance;
  final bound = configs.configFor(nyx.sessionId, nyx.pluginId) ??
      configs.configFor(nyx.sessionId, alias);
  if (bound != null) return bound;
  final scope = await nyx.variables.readScope(NyxVariableScope.chat);
  final plugins = readMap(scope[nativeCardPluginsVariable]);
  return plugins?[nyx.pluginId] ?? plugins?[alias];
}
