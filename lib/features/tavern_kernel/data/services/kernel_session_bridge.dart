// 将真实会话数据源绑定到单次运行，把超时、撤销和激活失效租约贯穿所有调用。
import 'kernel_host_bridge.dart';
import 'kernel_session_data_source.dart';
import 'kernel_snapshot.dart';

final class KernelSessionBridge implements KernelHostBridge, KernelReadonlyHostBridge {
  KernelSessionBridge({
    required this.sessionId,
    required this.epoch,
    required this.source,
  });

  final String sessionId;
  final int epoch;
  final KernelSessionDataSource source;
  final _runLease = KernelWriteLease();
  final _calls = <KernelWriteLease>{};

  bool get isCurrent => _runLease.isCurrent && source.isCurrent(sessionId, epoch);

  @override
  Set<String> get supportedFeatures => source.supportedFeatures;
  @override
  Set<String> get supportedMethods => source.supportedMethods;

  void revoke() {
    _runLease.cancel();
    for (final lease in _calls) {
      lease.cancel();
    }
    _calls.clear();
  }

  Future<T> _withLease<T>(
    KernelWriteLease caller,
    Future<T> Function(KernelWriteLease) action,
  ) async {
    final lease = KernelWriteLease(parent: caller, isCurrent: () => isCurrent);
    lease.check();
    _calls.add(lease);
    try {
      final result = await action(lease);
      lease.check();
      return result;
    } finally {
      _calls.remove(lease);
      lease.cancel();
    }
  }

  @override
  Future<KernelSnapshot> snapshot({required KernelWriteLease lease}) =>
      _withLease(lease, (call) => source.snapshot(sessionId, epoch, lease: call));

  @override
  Future<Map<String, Object?>> dispatchRead(
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) => _withLease(lease, (call) => source.dispatchRead(
    sessionId, epoch, method, params, lease: call,
  ));

  @override
  Future<KernelSnapshot> replaceVariables({
    required int expectedRevision,
    required String opId,
    required KernelVariableTarget target,
    required Map<String, Object?> variables,
    required KernelWriteLease lease,
  }) => _withLease(lease, (call) => source.replaceVariables(
    sessionId, epoch, expectedRevision: expectedRevision, opId: opId,
    target: target, variables: variables, lease: call,
  ));

  @override
  Future<void> flush(KernelWriteLease lease) =>
      _withLease(lease, (call) => source.flush(sessionId, epoch, lease: call));

  @override
  Future<void> emit(String event, List<Object?> args, {
    required bool awaitListeners,
    required KernelWriteLease lease,
  }) => _withLease(lease, (call) => source.emit(
    sessionId, epoch, event, args, awaitListeners: awaitListeners, lease: call,
  ));
}
