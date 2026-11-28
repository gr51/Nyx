// 验证脚本租约的期限、顺序校验、撤销通知和未结束工作配额。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';

CompatibilityScriptIdentity identity(int id, {int generation = 1}) => (
  sessionId: 'session',
  epoch: 1,
  generation: generation,
  frameId: 'message',
  documentUrl: 'ticket',
  revision: 1,
  requestId: id,
  requestLeaseId: id.toRadixString(16).padLeft(48, '0'),
  documentLeaseId: 'a'.padLeft(48, 'a'),
);

Matcher rejection(String code) => throwsA(
  isA<CompatibilityScriptLeaseRejection>().having(
    (error) => error.code,
    'code',
    code,
  ),
);

void main() {
  test(
    'lease exposes trusted identity and decreasing native deadline',
    () async {
      var now = Duration.zero;
      final registry = CompatibilityScriptLeaseRegistry(monotonicNow: () => now)
        ..beginGeneration(1);
      final reply = Completer<Object?>();
      late CompatibilityScriptLease lease;
      final request = identity(1);
      final response = expectLater(
        registry.run(
          request,
          remainingTimeout: const Duration(milliseconds: 1200),
          isCurrent: () => true,
          dispatch: (value) {
            lease = value;
            return reply.future;
          },
        ),
        rejection('timeout'),
      );
      expect(lease.identity, request);
      expect(lease.remainingTime, const Duration(milliseconds: 1200));
      now += const Duration(milliseconds: 1199);
      expect(lease.remainingTime, const Duration(milliseconds: 1));
      now += const Duration(milliseconds: 1);
      expect(lease.remainingTime, Duration.zero);
      expect(await lease.ended, CompatibilityScriptRevocation.timeout);
      await response;
      reply.complete('late');
      expect(lease.remainingTime, Duration.zero);
    },
  );

  test(
    'deadline is capped and finished lease retains identity but no time',
    () async {
      final registry = CompatibilityScriptLeaseRegistry(
        monotonicNow: () => Duration.zero,
      )..beginGeneration(1);
      late CompatibilityScriptLease lease;
      expect(
        await registry.run(
          identity(1),
          remainingTimeout: const Duration(hours: 1),
          isCurrent: () => true,
          dispatch: (value) async {
            lease = value;
            expect(lease.remainingTime, const Duration(seconds: 30));
            return 'done';
          },
        ),
        'done',
      );
      expect(lease.identity, identity(1));
      expect(lease.remainingTime, Duration.zero);
      expect(await lease.ended, isNull);
    },
  );

  test('expired deadline is consumed without dispatch or replay', () async {
    final registry = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
    var calls = 0;
    Future<Object?> run(Duration timeout) => registry.run(
      identity(1),
      remainingTimeout: timeout,
      isCurrent: () => true,
      dispatch: (_) async => ++calls,
    );
    await expectLater(run(Duration.zero), rejection('timeout'));
    await expectLater(run(const Duration(seconds: 30)), rejection('stale'));
    expect(calls, 0);
  });

  testWidgets('local deadline signals cancellation without a host result', (
    tester,
  ) async {
    final registry = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
    final hung = Completer<Object?>();
    late CompatibilityScriptLease lease;
    final response = expectLater(
      registry.run(
        identity(1),
        isCurrent: () => true,
        dispatch: (value) {
          lease = value;
          return hung.future;
        },
      ),
      rejection('timeout'),
    );
    await tester.pump(const Duration(seconds: 29));
    expect(lease.isCurrent(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(lease.isCurrent(), isFalse);
    expect(await lease.ended, CompatibilityScriptRevocation.timeout);
    await response;
    hung.complete(null);
    await tester.pump();
  });

  test('overdue request cannot commit before timer callback runs', () async {
    var now = Duration.zero;
    final registry = CompatibilityScriptLeaseRegistry(monotonicNow: () => now)
      ..beginGeneration(1);
    final reply = Completer<Object?>();
    late CompatibilityScriptLease lease;
    final response = expectLater(
      registry.run(
        identity(1),
        isCurrent: () => true,
        dispatch: (value) {
          lease = value;
          return reply.future;
        },
      ),
      rejection('timeout'),
    );
    now += const Duration(seconds: 30);
    reply.complete('late');
    await response;
    expect(lease.revocation, CompatibilityScriptRevocation.timeout);
  });

  test(
    'revocation beats a queued success and repeated revokes are ignored',
    () async {
      final registry = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
      final reply = Completer<Object?>.sync();
      late CompatibilityScriptLease lease;
      final request = identity(1);
      final response = expectLater(
        registry.run(
          request,
          isCurrent: () => true,
          dispatch: (value) {
            lease = value;
            return reply.future;
          },
        ),
        rejection('cancelled'),
      );
      reply.complete('would be successful');
      registry.revoke(request, CompatibilityScriptRevocation.cancelled);
      registry.revoke(request, CompatibilityScriptRevocation.closed);
      expect(lease.isCurrent(), isFalse);
      expect(await lease.ended, CompatibilityScriptRevocation.cancelled);
      await response;
    },
  );

  test(
    'duplicates, out of order requests and completed replay never run',
    () async {
      final registry = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
      final reply = Completer<Object?>();
      var calls = 0;
      Future<Object?> run(int id) => registry.run(
        identity(id),
        isCurrent: () => true,
        dispatch: (_) {
          calls++;
          return reply.future;
        },
      );
      final first = run(2);
      await expectLater(run(2), rejection('stale'));
      await expectLater(run(1), rejection('stale'));
      reply.complete('done');
      expect(await first, 'done');
      await expectLater(run(2), rejection('stale'));
      expect(calls, 1);
    },
  );

  testWidgets('sixteen hung jobs stay charged after surface replacement', (
    tester,
  ) async {
    final budget = CompatibilityScriptWorkBudget();
    final registry = CompatibilityScriptLeaseRegistry(workBudget: budget)
      ..beginGeneration(1);
    final hosts = List.generate(16, (_) => Completer<Object?>());
    final responses = [
      for (var i = 0; i < hosts.length; i++)
        expectLater(
          registry.run(
            identity(i + 1),
            isCurrent: () => true,
            dispatch: (_) => hosts[i].future,
          ),
          rejection('stale'),
        ),
    ];
    var newCalls = 0;
    Future<Object?> newRequest(int id, {int generation = 1}) => registry.run(
      identity(id, generation: generation),
      isCurrent: () => true,
      dispatch: (_) async => ++newCalls,
    );
    await expectLater(newRequest(17), rejection('busy'));
    registry.beginGeneration(2);
    await Future.wait(responses);
    await expectLater(newRequest(1, generation: 2), rejection('busy'));
    final replacement = CompatibilityScriptLeaseRegistry(workBudget: budget)
      ..beginGeneration(1);
    Future<Object?> replacementRequest(int id) => replacement.run(
      identity(id),
      isCurrent: () => true,
      dispatch: (_) async => ++newCalls,
    );
    await expectLater(replacementRequest(1), rejection('busy'));
    expect(newCalls, 0);
    hosts.first.completeError(StateError('late failure'));
    await tester.pump();
    await expectLater(newRequest(1, generation: 2), rejection('stale'));
    expect(await replacementRequest(2), 1);
    // 故意保持其他 Future 挂起；testWidgets 会检查租约没有遗留计时器。
  });
}
