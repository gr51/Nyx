// 由会话持有插件执行集合，按实例替换回收；可见 surface 不参与执行所有权。
import 'local_plugin_runtime.dart';

final class LocalPluginExecutionManager {
  final _runtimes = <LocalPluginRuntime>{};
  bool _disposed = false;

  /// 新实例先归管理器所有再启动，异步创建期间同样能被会话撤销。
  Future<void> retain(LocalPluginRuntime runtime) async {
    if (_disposed) {
      runtime.dispose();
      return;
    }
    if (!_runtimes.add(runtime)) return;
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
