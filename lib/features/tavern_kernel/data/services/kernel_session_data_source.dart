// 定义单次会话激活的数据源边界，真实提交与读取均须检查调用租约。
import 'kernel_host_bridge.dart';
import 'kernel_snapshot.dart';

abstract interface class KernelSessionDataSource {
  Set<String> get supportedFeatures;
  Set<String> get supportedMethods;
  bool isCurrent(String sessionId, int epoch);

  Future<KernelSnapshot> snapshot(String sessionId, int epoch, {
    required KernelWriteLease lease,
  });

  Future<Map<String, Object?>> dispatchRead(
    String sessionId,
    int epoch,
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  });

  /// revision、opId 幂等和 lease 必须在同一原子提交点检查，持久化后才确认。
  Future<KernelSnapshot> replaceVariables(String sessionId, int epoch, {
    required int expectedRevision,
    required String opId,
    required KernelVariableTarget target,
    required Map<String, Object?> variables,
    required KernelWriteLease lease,
  });

  /// 只能等待这一会话文档接受的写入，不能用全局保存队列冒充状态栅栏。
  Future<void> flush(String sessionId, int epoch, {
    required KernelWriteLease lease,
  });

  Future<void> emit(String sessionId, int epoch, String event, List<Object?> args, {
    required bool awaitListeners,
    required KernelWriteLease lease,
  });
}
