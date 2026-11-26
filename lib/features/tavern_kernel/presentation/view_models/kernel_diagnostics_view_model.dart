// 汇总当前会话内核的真实生命周期与可提供能力，只接受当前挂载者的恢复动作。
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'kernel_session_host_controller.dart';

final class KernelDiagnosticsViewModel extends ChangeNotifier {
  Object? _owner;
  KernelSessionHostState _state = KernelSessionHostState.detached;
  Set<String> _features = const {};
  Future<void> Function()? _retry;
  bool _retrying = false;
  bool _notificationPending = false;
  bool _disposed = false;

  KernelSessionHostState get state => _state;
  Set<String> get features => _features;
  bool get retrying => _retrying;
  bool get canRetry =>
      !_retrying && _state == KernelSessionHostState.failed && _retry != null;

  void report({
    required Object owner,
    required KernelSessionHostState state,
    Set<String> features = const {},
    Future<void> Function()? retry,
  }) {
    if (_disposed) return;
    final changed = !identical(_owner, owner) ||
        _state != state || !setEquals(_features, features) ||
        (_retry == null) != (retry == null);
    if (!identical(_owner, owner)) _retrying = false;
    _owner = owner;
    _state = state;
    _features = Set.unmodifiable(features);
    _retry = retry;
    if (changed) _notify();
  }

  void detach(Object owner) {
    if (_disposed || !identical(_owner, owner)) return;
    _owner = null;
    _state = KernelSessionHostState.detached;
    _features = const {};
    _retry = null;
    _retrying = false;
    _notify();
  }

  Future<void> retry() async {
    if (!canRetry) return;
    final owner = _owner;
    final action = _retry!;
    _retrying = true;
    _notify();
    try {
      await action();
    } catch (_) {
      if (!_disposed && identical(_owner, owner)) {
        _state = KernelSessionHostState.failed;
      }
    } finally {
      if (!_disposed && identical(_owner, owner)) {
        _retrying = false;
        _notify();
      }
    }
  }

  // A mount can report while the route tree is building; publish after it settles.
  void _notify() {
    if (_notificationPending) return;
    _notificationPending = true;
    scheduleMicrotask(() {
      _notificationPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    _retry = null;
    super.dispose();
  }
}
