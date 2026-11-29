// 验证原生 RPC 调度、租约、JSON 边界与固定错误分类。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_rpc_adapter.dart';

final class _Request implements KernelNativeRequestContext {
  _Request({DateTime? deadline})
    : deadline = deadline ?? DateTime.now().add(const Duration(minutes: 1));

  final revocation = Completer<void>();
  @override
  final DateTime deadline;
  @override
  Future<void> get revoked => revocation.future;
  @override
  bool Function() get isCurrent => () => true;
  @override
  int get messageIndex => 0;
  @override
  String get documentId => 'document';
  @override
  CompatibilityScriptLease? get nativeLease => null;
}

final class _Host implements KernelNativeHostBridge {
  _Host(this.handle);

  final FutureOr<Object?> Function(
    String method,
    Map<String, Object?> params,
    KernelWriteLease lease,
  ) handle;
  final calls = <String>[];

  @override
  Set<String> get supportedNativeMethods => const {
    'chat.messages.set', 'storage.entries.set',
    'generation.start', 'generation.raw', 'generation.cancel',
  };

  @override
  Future<Object?> dispatchNative(
    String method,
    Map<String, Object?> params, {
    required KernelNativeRequestContext request,
    required KernelWriteLease lease,
  }) async {
    calls.add(method);
    return handle(method, params, lease);
  }
}

Matcher _failure(KernelError code) =>
    throwsA(isA<KernelFailure>().having((error) => error.code, 'code', code));

void main() {
  for (final generation in ['generation.start', 'generation.raw']) {
    test('cancellation bypasses a blocked $generation and serial writes', () async {
      final started = Completer<void>();
      final generationDone = Completer<String>();
      final writeStarted = Completer<void>();
      final writeDone = Completer<void>();
      final host = _Host((method, params, lease) async {
        if (method == generation) {
          started.complete();
          return generationDone.future;
        }
        if (method == 'chat.messages.set') {
          writeStarted.complete();
          await writeDone.future;
          return 'written';
        }
        expect(method, 'generation.cancel');
        expect(params['generation_id'], 'job');
        generationDone.complete('stopped');
        return true;
      });
      final adapter = KernelNativeRpcAdapter(host: host);
      addTearDown(adapter.dispose);

      final runningWrite = adapter.dispatch('chat.messages.set', {}, request: _Request());
      await writeStarted.future;
      final running = adapter.dispatch(generation, {}, request: _Request());
      await started.future.timeout(const Duration(seconds: 2));
      expect(
        await adapter.dispatch('generation.cancel', {'generation_id': 'job'},
          request: _Request()).timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(await running, 'stopped');
      expect(writeDone.isCompleted, isFalse);
      writeDone.complete();
      expect(await runningWrite, 'written');
      expect(host.calls, ['chat.messages.set', generation, 'generation.cancel']);
    });
  }

  test('reserves one bounded cancel slot and does not release work on revocation', () async {
    final workDone = Completer<void>();
    final cancelStarted = Completer<void>();
    final cancelDone = Completer<void>();
    final host = _Host((method, params, lease) async {
      if (method == 'generation.cancel') {
        cancelStarted.complete();
        await cancelDone.future;
        return true;
      }
      await workDone.future;
      lease.check();
      return 'done';
    });
    final adapter = KernelNativeRpcAdapter(host: host);
    addTearDown(adapter.dispose);
    final revoked = _Request();
    final first = adapter.dispatch('generation.start', {}, request: revoked);
    final firstFailure = expectLater(first, _failure(KernelError.unavailable));
    final remaining = [
      for (var i = 0; i < KernelProtocol.maxPending - 2; i++)
        adapter.dispatch('generation.raw', {}, request: _Request()),
    ];
    await expectLater(adapter.dispatch('chat.messages.set', {}, request: _Request()),
      _failure(KernelError.limit));
    revoked.revocation.complete();
    await revoked.revoked;
    await expectLater(adapter.dispatch('generation.start', {}, request: _Request()),
      _failure(KernelError.limit));

    final cancel = adapter.dispatch('generation.cancel', {}, request: _Request());
    await cancelStarted.future.timeout(const Duration(seconds: 2));
    expect(host.calls, hasLength(KernelProtocol.maxPending));
    await expectLater(adapter.dispatch('generation.cancel', {}, request: _Request()),
      _failure(KernelError.limit));
    cancelDone.complete();
    expect(await cancel, isTrue);
    workDone.complete();
    await firstFailure;
    expect(await Future.wait(remaining), everyElement('done'));
    expect(await adapter.dispatch('generation.start', {}, request: _Request()), 'done');
  });

  test('copies bounded JSON without disturbing ordinary call order', () async {
    final started = Completer<void>();
    final writeDone = Completer<void>();
    final output = <Object?>[<String, Object?>{'count': 1}];
    final host = _Host((method, params, lease) async {
      if (method == 'chat.messages.set') {
        started.complete();
        await writeDone.future;
        return null;
      }
      final values = params['values'] as List<Object?>;
      expect(values, [1]);
      expect(() => values.add(2), throwsUnsupportedError);
      return output;
    });
    final adapter = KernelNativeRpcAdapter(host: host);
    addTearDown(adapter.dispose);
    final first = adapter.dispatch('chat.messages.set', {}, request: _Request());
    await started.future;
    final values = <Object?>[1];
    final second = adapter.dispatch('storage.entries.set', {'values': values},
      request: _Request());
    values.add(2);
    expect(host.calls, ['chat.messages.set']);
    writeDone.complete();
    expect(await first, isNull);
    final response = await second as List<Object?>;
    (output.single as Map<String, Object?>)['count'] = 2;
    expect(response, [{'count': 1}]);
    expect(() => response.add(null), throwsUnsupportedError);
    expect(host.calls, ['chat.messages.set', 'storage.entries.set']);
  });

  test('rejects unsupported methods and invalid or oversized input and output', () async {
    final host = _Host((method, params, lease) => params['bad'] == true
        ? Object()
        : params['large'] == true
        ? List.filled(65537, 'x').join()
        : 'ok');
    final adapter = KernelNativeRpcAdapter(host: host);
    addTearDown(adapter.dispose);
    expect(adapter.supportedMethods, contains('generation.cancel'));
    await expectLater(adapter.dispatch('kernel.negotiate', {}, request: _Request()),
      _failure(KernelError.unavailable));
    await expectLater(adapter.dispatch('generation.cancel', {'object': Object()},
      request: _Request()), _failure(KernelError.invalid));
    await expectLater(adapter.dispatch('generation.raw', {'text': List.filled(65537, 'x').join()},
      request: _Request()), _failure(KernelError.limit));
    expect(host.calls, isEmpty);
    await expectLater(adapter.dispatch('storage.entries.set', {'bad': true},
      request: _Request()), _failure(KernelError.invalid));
    await expectLater(adapter.dispatch('storage.entries.set', {'large': true},
      request: _Request()), _failure(KernelError.limit));
    expect(await adapter.dispatch('storage.entries.set', {}, request: _Request()), 'ok');
  });

  test('preserves only fixed host StateError codes and typed kernel failures', () async {
    final host = _Host((method, params, lease) {
      final code = params['code'] as String?;
      if (code != null) throw StateError(code);
      if (params['unexpected'] == true) throw Exception('private details');
      KernelProtocol.fail(KernelError.denied);
    });
    final adapter = KernelNativeRpcAdapter(host: host);
    addTearDown(adapter.dispose);
    for (final code in [
      'busy', 'conflict', 'denied', 'invalid', 'limit', 'revoked', 'save_failed',
      'stale', 'storage_needs_reset', 'unavailable',
    ]) {
      await expectLater(adapter.dispatch('storage.entries.set', {'code': code},
        request: _Request()),
        throwsA(isA<StateError>().having((error) => error.message, 'message', code)));
    }
    await expectLater(adapter.dispatch('storage.entries.set', {'code': 'busy: private details'},
      request: _Request()), _failure(KernelError.unavailable));
    await expectLater(adapter.dispatch('storage.entries.set', {'unexpected': true},
      request: _Request()), _failure(KernelError.unavailable));
    await expectLater(adapter.dispatch('storage.entries.set', {}, request: _Request()),
      _failure(KernelError.denied));
  });

  test('rejects expired and revoked leases before host entry', () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    final host = _Host((method, params, lease) async {
      started.complete();
      await gate.future;
      return 'done';
    });
    final adapter = KernelNativeRpcAdapter(host: host);
    addTearDown(adapter.dispose);
    final expired = _Request(deadline: DateTime.now().subtract(const Duration(seconds: 1)));
    await expectLater(adapter.dispatch('generation.cancel', {}, request: expired),
      _failure(KernelError.unavailable));
    final preRevoked = _Request()..revocation.complete();
    await expectLater(adapter.dispatch('generation.cancel', {}, request: preRevoked),
      _failure(KernelError.unavailable));
    expect(host.calls, isEmpty);

    final first = adapter.dispatch('chat.messages.set', {}, request: _Request());
    await started.future;
    final deadline = DateTime.now().add(const Duration(milliseconds: 50));
    final queued = adapter.dispatch('storage.entries.set', {}, request: _Request(deadline: deadline));
    final queuedFailure = expectLater(queued, _failure(KernelError.unavailable));
    await Future<void>.delayed(deadline.difference(DateTime.now()) +
      const Duration(milliseconds: 5));
    gate.complete();
    expect(await first, 'done');
    await queuedFailure;
    expect(host.calls, ['chat.messages.set']);
  });

  test('dispose invalidates an active lease and rejects later cancellation', () async {
    final started = Completer<KernelWriteLease>();
    final gate = Completer<void>();
    final host = _Host((method, params, lease) async {
      started.complete(lease);
      await gate.future;
      throw StateError('conflict');
    });
    final adapter = KernelNativeRpcAdapter(host: host);
    final running = adapter.dispatch('generation.start', {}, request: _Request());
    final runningFailure = expectLater(running, _failure(KernelError.unavailable));
    final lease = await started.future;
    expect(lease.isCurrent, isTrue);
    adapter.dispose();
    expect(lease.isCurrent, isFalse);
    await expectLater(adapter.dispatch('generation.cancel', {}, request: _Request()),
      _failure(KernelError.unavailable));
    gate.complete();
    await runningFailure;
    expect(host.calls, ['generation.start']);
  });
}
