// 按会话登记卡片声明的插件配置，宿主在打开会话时绑定、关闭时解绑；核心只依赖此目录接口。
import 'dart:async';

/// 未经宿主绑定时，插件从该会话变量读取 `{插件ID: 配置}`。
const nativeCardPluginsVariable = 'nativeCardPlugins';

/// 会话级配置目录。宿主绑定当前卡片的 `card.native`，插件按会话读取。
/// 放在插件领域层而非某个具体插件内，核心因此不必依赖具体插件实现。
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
    final plugins = _readMap(native['plugins']) ?? const <String, Object?>{};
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

  void clear() {
    if (_bySession.isEmpty) return;
    final sessions = _bySession.keys.toList(growable: false);
    _bySession.clear();
    for (final sessionId in sessions) {
      _changes.add(sessionId);
    }
  }

  /// 只接受字符串键的映射，其余键忽略。
  static Map<String, Object?>? _readMap(Object? value) => value is Map
      ? {
          for (final entry in value.entries)
            if (entry.key is String) entry.key as String: entry.value,
        }
      : null;
}
