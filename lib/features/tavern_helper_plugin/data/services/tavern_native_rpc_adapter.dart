// 按会话租约串行分发已授权的酒馆兼容原生调用，生成与取消独立准入。
import 'dart:async';

import 'tavern_native_host_bridge.dart';
import 'tavern_protocol.dart';

/// Local application entry for already-authorized native calls. This is not a
/// renderer wire protocol and does not manufacture/upgrade wire feature grants.
/// Business owners still enforce authorization, resource limits and session CAS.
final class TavernNativeRpcAdapter {
  TavernNativeRpcAdapter({required this.host});

  static const _cancelMethod = 'generation.cancel';
  static const _generationMethods = {'generation.start', 'generation.raw'};
  static const _hostErrorCodes = {
    'busy',
    'conflict',
    'denied',
    'invalid',
    'limit',
    'revoked',
    'save_failed',
    'stale',
    'storage_needs_reset',
    'unavailable',
    'unsupported',
    'not_found',
  };

  final TavernNativeHostBridge host;
  Future<void> _tail = Future<void>.value();
  int _pending = 0;
  bool _cancelPending = false;
  bool _closed = false;

  Set<String> get supportedMethods =>
      Set<String>.unmodifiable(host.supportedNativeMethods);

  bool _isCurrent(TavernNativeRequestContext request, DateTime deadline) {
    try {
      return !_closed &&
          DateTime.now().isBefore(deadline) &&
          request.isCurrent() &&
          (request.nativeLease?.isCurrent() ?? true);
    } catch (_) {
      return false;
    }
  }

  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required TavernNativeRequestContext request,
  }) async {
    if (_closed) TavernProtocol.fail(TavernError.unavailable);
    final cancel = method == _cancelMethod;
    late final DateTime deadline;
    late final Map<String, Object?> safe;
    late final Future<void> revoked;
    try {
      deadline = request.deadline;
      if (!_isCurrent(request, deadline)) {
        TavernProtocol.fail(TavernError.unavailable);
      }
      // Keep one slot for cancellation even when ordinary work is saturated.
      if (cancel ? _cancelPending : _pending >= TavernProtocol.maxPending - 1) {
        TavernProtocol.fail(TavernError.limit);
      }
      if (!host.supportedNativeMethods.contains(method)) {
        TavernProtocol.fail(TavernError.unavailable);
      }
      safe = TavernProtocol.object(params);
      revoked = request.revoked;
    } on TavernFailure {
      rethrow;
    } catch (_) {
      TavernProtocol.fail(TavernError.unavailable);
    }

    final lease = TavernWriteLease(
      isCurrent: () => _isCurrent(request, deadline),
    );
    void Function()? revoke = lease.cancel;
    unawaited(
      revoked.then<void>(
        (_) => revoke?.call(),
        onError: (Object _) => revoke?.call(),
      ),
    );
    if (cancel) {
      _cancelPending = true;
    } else {
      _pending++;
    }

    Future<Object?> run() async {
      var inHost = false;
      try {
        lease.check();
        inHost = true;
        final result = await host.dispatchNative(
          method,
          safe,
          request: request,
          lease: lease,
        );
        inHost = false;
        lease.check();
        final copied = TavernProtocol.copyJson(result);
        lease.check();
        return copied;
      } catch (error) {
        lease.check();
        if (error is TavernFailure) rethrow;
        if (inHost && error is StateError) {
          final code = error.message;
          if (_hostErrorCodes.contains(code)) throw StateError(code);
        }
        TavernProtocol.fail(TavernError.unavailable);
      } finally {
        // The native caller may settle its RPC on revocation, but this Future
        // and the gate must track the real host work until it exits.
        revoke = null;
        lease.cancel();
        if (cancel) {
          _cancelPending = false;
        } else {
          _pending--;
        }
      }
    }

    // Generation owners control admission to their potentially long jobs.
    // Cancellation must reach them without waiting for generation or writes.
    if (cancel ||
        _generationMethods.contains(method) ||
        method.startsWith('ui.')) {
      return Future<Object?>.microtask(run);
    }
    final response = _tail.then((_) => run());
    _tail = response.then<void>((_) {}, onError: (Object _) {});
    return response;
  }

  void dispose() => _closed = true;
}
