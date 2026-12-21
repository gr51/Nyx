// 由会话持有插件执行集合，按实例替换回收；可见 surface 不参与执行所有权。
import 'package:flutter/foundation.dart';

import 'local_plugin_runtime.dart';

final class LocalPluginExecutionManager {
  final _runtimes = <LocalPluginRuntime>{};
  bool _disposed = false;

  /// 通用无头插件判定：仅基于能力与运行时接口需求，不硬编码任何插件 ID。
  static bool isEligibleForQuickJs(PluginRuntimeConfiguration configuration) =>
      isHeadlessQuickJsEligible(configuration);

  /// 新实例先归管理器所有再启动，异步创建期间同样能被会话撤销。
  Future<void> retain(LocalPluginRuntime runtime) async {
    if (_disposed) {
      runtime.dispose();
      return;
    }
    if (!_runtimes.add(runtime)) return;
    final engine = isEligibleForQuickJs(runtime.configuration)
        ? 'quickjs-ng'
        : 'webview';
    debugPrint(
      '[nyx-plugin-exec] retain plugin=${runtime.configuration.instanceId} '
      'engine=$engine',
    );
    await runtime.start();
  }

  void release(LocalPluginRuntime runtime) {
    if (_runtimes.remove(runtime)) runtime.dispose();
  }

  void clear() {
    final previous = _runtimes.toList();
    _runtimes.clear();
    for (final runtime in previous) {
      runtime.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
  }
}
