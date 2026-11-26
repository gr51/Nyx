// 定义内核宿主窄接口及可撤销提交租约，不依赖会话持久化主模型。
import 'kernel_protocol.dart';
import 'kernel_snapshot.dart';

/// 宿主只返回批准的消息/变量投影，不含模型配置、凭据或 URL。
abstract interface class KernelHostBridge {
  Future<KernelSnapshot> snapshot();

  /// 在原子提交点校验 revision、opId 幂等性和 lease.check()，持久化后才返回。
  Future<KernelSnapshot> replaceVariables({
    required int expectedRevision,
    required String opId,
    required KernelVariableTarget target,
    required Map<String, Object?> variables,
    required KernelWriteLease lease,
  });

  /// 返回前，所有在此调用前接受的写操作须已持久化。
  Future<void> flush(KernelWriteLease lease);

  /// true 等待宿主监听器；false 只完成同步调用阶段。禁止反射回来源帧。
  Future<void> emit(String event, List<Object?> args, {
    required bool awaitListeners,
    required KernelWriteLease lease,
  });
}

final class KernelWriteLease {
  KernelWriteLease();
  bool _active = true;
  bool get isCurrent => _active;

  void check() {
    if (!_active) {
      KernelProtocol.fail(KernelError.unavailable);
    }
  }

  void cancel() {
    _active = false;
  }
}
