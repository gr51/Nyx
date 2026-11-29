// 定义内核宿主窄接口及可撤销提交租约，不依赖会话持久化主模型。
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';

import 'kernel_protocol.dart';
import 'kernel_snapshot.dart';

/// 宿主只返回批准的消息/变量投影，不含模型配置、凭据或 URL。
abstract interface class KernelHostBridge {
  /// 只声明已接到真实数据源的方法；授权集合不能代替实现集合。
  Set<String> get supportedFeatures;
  Set<String> get supportedMethods;

  Future<KernelSnapshot> snapshot({required KernelWriteLease lease});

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

/// 会话元数据与资源独立于消息快照；只读资源可用不意味着 chat/vars 可用。
abstract interface class KernelReadonlyHostBridge {
  Future<Map<String, Object?>> dispatchRead(
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  });
}

/// 消息 API 宿主窄接口，仅在宿主支持 chat.messages.* 且协商对应权限时启用。
abstract interface class KernelMessageHostBridge {
  Future<Map<String, Object?>> dispatchMessage(
    String method,
    Map<String, Object?> params, {
    required String frameId,
    required Set<String> capabilities,
    required int expectedRevision,
    String? opId,
    required KernelWriteLease lease,
  });
}

/// Application-local native RPC authority. None of these fields is decoded
/// from script params; the native document registry supplies the actual lease.
/// This is deliberately not a wire-v1 feature grant or a plugin capability.
abstract interface class KernelNativeRequestContext {
  int get messageIndex;
  String get documentId;
  bool Function() get isCurrent;
  DateTime get deadline;
  Future<void> get revoked;
  CompatibilityScriptLease? get nativeLease;
}

/// Native business port shared by application callers and compatibility
/// translators. Implementations retain session authorization and commit guards.
/// A partial method never implies the complete wire-v1 feature is implemented.
abstract interface class KernelNativeHostBridge {
  Set<String> get supportedNativeMethods;
  Future<Object?> dispatchNative(
    String method,
    Map<String, Object?> params, {
    required KernelNativeRequestContext request,
    required KernelWriteLease lease,
  });
}

final class KernelWriteLease {
  KernelWriteLease({this._parent, this._isCurrent});

  final KernelWriteLease? _parent;
  final bool Function()? _isCurrent;
  bool _active = true;
  bool get isCurrent => _active && (_parent?.isCurrent ?? true) &&
      (_isCurrent?.call() ?? true);

  void check() {
    if (!isCurrent) {
      KernelProtocol.fail(KernelError.unavailable);
    }
  }

  void cancel() {
    _active = false;
  }
}
