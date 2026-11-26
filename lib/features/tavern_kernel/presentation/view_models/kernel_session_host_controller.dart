// 管理会话单次 renderer owner、运行租约、精确能力协商及关闭后递增 epoch 重试。
import 'dart:async';

import 'package:nyx/core/platform/kernel/kernel_host_platform.dart';

import '../../data/services/kernel_protocol.dart';
import '../../data/services/kernel_rpc_adapter.dart';
import '../../data/services/kernel_session_bridge.dart';
import '../../data/services/kernel_session_data_source.dart';

enum KernelSessionHostState { detached, starting, active, suspended, failed, closed }

final class KernelSessionHostController {
  KernelSessionHostController({
    required this.sessionId,
    required int epoch,
    required KernelSessionDataSource Function(int epoch) sourceFactory,
    Set<String> requestedFeatures = const {'state.v1'},
    Set<String> grantedFeatures = const {'state.v1'},
    KernelHostTransport Function()? platformFactory,
    this.onStateChanged,
  }) : _epoch = epoch,
       _sourceFactory = sourceFactory,
       _requested = Set.unmodifiable(requestedFeatures),
       _granted = Set.unmodifiable(grantedFeatures),
       _platformFactory = platformFactory ?? KernelHostPlatform.new {
    KernelHostScope(sessionId: sessionId, epoch: epoch);
    if (!KernelProtocol.validFeatures(_requested) ||
        !KernelProtocol.validFeatures(_granted)) {
      throw ArgumentError('Invalid kernel capabilities');
    }
  }

  static final _owners = <String, _Run>{};
  final String sessionId;
  int _epoch;
  int get epoch => _epoch;
  final KernelSessionDataSource Function(int epoch) _sourceFactory;
  final Set<String> _requested;
  final Set<String> _granted;
  final KernelHostTransport Function() _platformFactory;
  final void Function()? onStateChanged;
  KernelSessionHostState _state = KernelSessionHostState.detached;
  KernelSessionHostState get state => _state;
  String? get frameId => _run?.scope.frameId;
  Set<String> _offeredFeatures = const {};
  Set<String> get offeredFeatures => _offeredFeatures;
  Set<String> get negotiatedFeatures => _run?.adapter.features ?? const {};
  bool get isClosed => _state == KernelSessionHostState.closed;
  _Run? _run;
  Future<void> _cleanup = Future.value();
  int _generation = 0;

  void _setState(KernelSessionHostState value) {
    _state = value;
    try { onStateChanged?.call(); } catch (_) {
      // 观察者不拥有运行；观察失败不能中断撤销和原生关闭。
    }
  }

  Future<bool> attach(int viewId) async {
    if (_state != KernelSessionHostState.detached || viewId < 0) return false;
    final generation = ++_generation;
    _setState(KernelSessionHostState.starting);
    if (_generation != generation || _state != KernelSessionHostState.starting) return false;
    if (_owners.containsKey(sessionId)) {
      _setState(KernelSessionHostState.failed);
      return false;
    }
    KernelSessionBridge? bridge;
    KernelRpcAdapter? adapter;
    KernelHostTransport? platform;
    _Run? admitted;
    try {
      final scope = KernelHostScope(sessionId: sessionId, epoch: _epoch);
      bridge = KernelSessionBridge(
        sessionId: sessionId, epoch: _epoch, source: _sourceFactory(_epoch),
      );
      adapter = KernelRpcAdapter(host: bridge, frameId: scope.frameId,
        features: KernelProtocol.supportedSubset(_requested.intersection(_granted)));
      _offeredFeatures = adapter.offeredFeatures;
      if (!bridge.isCurrent || !_offeredFeatures.contains('state.v1')) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      platform = _platformFactory();
      final run = _Run(scope, platform, bridge, adapter);
      if (_generation != generation || _state != KernelSessionHostState.starting) {
        bridge.revoke();
        adapter.dispose();
        await platform.close();
        return false;
      }
      admitted = run;
      _run = run;
      _owners[sessionId] = run;
      _setState(KernelSessionHostState.starting);
      if (!_current(run)) return false;
      final started = await platform.start(
        viewId: viewId, scope: scope, features: adapter.offeredFeatures,
        receive: (raw) {
          if (!run.bridge.isCurrent) _terminate(run, KernelSessionHostState.failed);
          return run.adapter.receive(raw);
        },
        onClosed: () => _terminate(run, KernelSessionHostState.failed),
      );
      if (!_current(run) || !run.bridge.isCurrent || !started ||
          !run.adapter.features.contains('state.v1')) {
        _terminate(run, KernelSessionHostState.failed);
        await _cleanup;
        return false;
      }
      _setState(KernelSessionHostState.active);
      return _current(run);
    } catch (_) {
      if (admitted != null) {
        _terminate(admitted, KernelSessionHostState.failed);
      } else {
        bridge?.revoke();
        adapter?.dispose();
        if (platform != null) {
          _cleanup = Future<void>.sync(platform.close).catchError((Object _) {});
        }
        if (_generation == generation && _state == KernelSessionHostState.starting) {
          _setState(KernelSessionHostState.failed);
        }
      }
      await _cleanup;
      return false;
    }
  }

  bool _current(_Run run) => identical(_run, run) && !run.revoked;

  void _terminate(_Run run, KernelSessionHostState next) {
    if (!_current(run)) return;
    run.revoked = true;
    _run = null;
    run.bridge.revoke();
    run.adapter.dispose();
    // 先同步撤销；owner 绑定本次 run，旧 close 回调不能释放新 run。
    _cleanup = Future<void>.sync(run.platform.close).catchError((Object _) {}).then((_) {
      if (identical(_owners[sessionId], run)) _owners.remove(sessionId);
    });
    _setState(next);
  }

  Future<bool> retry({required int viewId}) => recreate(viewId: viewId, epoch: _epoch + 1);

  Future<bool> recreate({required int viewId, required int epoch}) async {
    if (isClosed || (_state != KernelSessionHostState.suspended &&
        _state != KernelSessionHostState.failed) || viewId < 0 || epoch <= _epoch ||
        epoch > 9007199254740991) return false;
    final generation = ++_generation;
    _epoch = epoch;
    _setState(KernelSessionHostState.starting);
    await _cleanup;
    if (_generation != generation || _state != KernelSessionHostState.starting) return false;
    _state = KernelSessionHostState.detached;
    return attach(viewId);
  }

  Future<void> suspend() {
    if (isClosed) return _cleanup;
    _generation++;
    final run = _run;
    if (run == null) {
      _setState(KernelSessionHostState.suspended);
    } else {
      _terminate(run, KernelSessionHostState.suspended);
    }
    return _cleanup;
  }

  Future<void> close() {
    if (isClosed) return _cleanup;
    _generation++;
    final run = _run;
    if (run == null) {
      // 不能提前释放仍在原生 close 中的 owner。
      _setState(KernelSessionHostState.closed);
    } else {
      _terminate(run, KernelSessionHostState.closed);
    }
    return _cleanup;
  }
}

final class _Run {
  _Run(this.scope, this.platform, this.bridge, this.adapter);
  final KernelHostScope scope;
  final KernelHostTransport platform;
  final KernelSessionBridge bridge;
  final KernelRpcAdapter adapter;
  bool revoked = false;
}
