// 验证会话事件分发的文档隔离、顺序、数据边界与租约取消行为。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_event_hub.dart';

Matcher _error(ChatCardEventError code) =>
    isA<ChatCardEventException>().having((error) => error.code, 'code', code);

void main() {
  late ChatCardEventHub hub;

  setUp(() => hub = ChatCardEventHub(isCurrent: () => true));
  tearDown(() => hub.revoke());

  ChatCardEventDocument attach() => hub.attachDocument(isCurrent: () => true);

  test(
    'registration is ordered and callback IDs belong to each document',
    () async {
      final first = attach();
      final second = attach();
      final order = <String>[];
      final original = first.on('event', 'shared', (_) => order.add('first'));
      second.on('event', 'shared', (_) => order.add('second'));
      first.on('event', 'other', (_) => order.add('third'));
      expect(
        first.once('event', 'shared', (_) => fail('duplicate callback')),
        same(original),
      );
      expect(second.remove('event', 'other'), isFalse);
      expect(await hub.dispatch('event', []), (
        delivered: 3,
        failed: 0,
        skipped: 0,
      ));
      expect(order, ['first', 'second', 'third']);
      expect(await hub.dispatch('event', [], target: second), (
        delivered: 1,
        failed: 0,
        skipped: 0,
      ));
      expect(order.last, 'second');
      final foreignHub = ChatCardEventHub(isCurrent: () => true);
      addTearDown(foreignHub.revoke);
      await expectLater(
        foreignHub.dispatch('event', [], target: first),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
    },
  );

  test(
    'once is removed before reentry; stale handles cannot stop replacements',
    () async {
      final document = attach();
      final order = <String>[];
      late ChatCardEventSubscription once;
      once = document.once('event', 'same', (delivery) async {
        order.add('once');
        expect(once.stop(), isFalse);
        document.on('event', 'same', (_) => order.add('new'));
        expect(once.stop(), isFalse);
        await expectLater(
          hub.dispatch('event', []),
          throwsA(_error(ChatCardEventError.reentrantDispatch)),
        );
        expect(await delivery.dispatch('event', []), (
          delivered: 2,
          failed: 0,
          skipped: 0,
        ));
      });
      document.on('event', 'tail', (_) => order.add('tail'));
      expect(await hub.dispatch('event', []), (
        delivered: 2,
        failed: 0,
        skipped: 0,
      ));
      expect(order, ['once', 'tail', 'new', 'tail']);
      expect(document.remove('event', 'same'), isTrue);
      expect(document.remove('event', 'same'), isFalse);
    },
  );

  test(
    'a queued event cannot reach a subsequently attached document',
    () async {
      final original = attach();
      original.on('event', 'listener', (_) => fail('revoked document'));
      final queued = hub.dispatch('event', []);
      original.revoke();
      final replacement = attach();
      var calls = 0;
      replacement.on('event', 'listener', (_) => calls++);
      expect(await queued, (delivered: 0, failed: 0, skipped: 1));
      expect(calls, 0);
      await hub.dispatch('event', []);
      expect(calls, 1);
      expect(
        () => original.on('event', 'late', (_) {}),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
    },
  );

  test(
    'removal during delivery skips the exact entry in the snapshot',
    () async {
      final document = attach();
      late ChatCardEventSubscription removed;
      final calls = <String>[];
      document.once('event', 'remover', (_) {
        expect(removed.stop(), isTrue);
        document.on('event', 'replace', (_) => calls.add('replacement'));
      });
      removed = document.on('event', 'replace', (_) => calls.add('removed'));
      expect(await hub.dispatch('event', []), (
        delivered: 1,
        failed: 0,
        skipped: 1,
      ));
      expect(calls, isEmpty);
      expect(await hub.dispatch('event', []), (
        delivered: 1,
        failed: 0,
        skipped: 0,
      ));
      expect(calls, ['replacement']);
    },
  );

  test('explicit moves affect only later snapshots', () async {
    final document = attach();
    final order = <String>[];
    final first = document.on('ordered', 'first', (_) => order.add('first'));
    document.on('ordered', 'middle', (_) => order.add('middle'));
    document.once('ordered', 'once', (_) => order.add('once'));
    final admitted = hub.enqueue('ordered', []);

    expect(
      document.on(
        'ordered',
        'first',
        (_) => fail('must keep original callback'),
        order: ChatCardEventOrder.last,
      ),
      same(first),
    );
    document.on(
      'ordered',
      'once',
      (_) => fail('must keep original once callback'),
      order: ChatCardEventOrder.first,
    );
    final reordered = hub.enqueue('ordered', []);

    expect(await admitted.result, (delivered: 3, failed: 0, skipped: 0));
    expect(await reordered.result, (delivered: 2, failed: 0, skipped: 1));
    expect(order, ['first', 'middle', 'once', 'middle', 'first']);
  });

  test('cancelling one admitted run releases its active listener', () async {
    final document = attach();
    final entered = Completer<ChatCardEventDelivery>();
    final lateAck = Completer<void>();
    document.once('event', 'held', (delivery) {
      entered.complete(delivery);
      return lateAck.future;
    });
    final active = hub.enqueue('event', []);
    final rejected = expectLater(
      active.result,
      throwsA(_error(ChatCardEventError.unavailable)),
    );
    final delivery = await entered.future;
    final subsequent = hub.enqueue('event', []);
    active.cancel();
    await rejected;
    await delivery.whenClosed;
    expect(delivery.isCurrent, isFalse);
    expect(await subsequent.result, (delivered: 0, failed: 0, skipped: 0));
    lateAck.completeError(StateError('late'));
  });

  test(
    'arguments are positional and snapshotted as deeply immutable JSON',
    () async {
      final document = attach();
      final values = <Object?>[3, null, true];
      final object = <String, Object?>{'values': values};
      final args = <Object?>[42, 'received', object];
      document.on('message', 'mutation', (delivery) {
        expect(delivery.event, 'message');
        expect(() => delivery.arguments[0] = 12, throwsUnsupportedError);
        final data = delivery.arguments[2]! as Map<String, Object?>;
        expect(() => data['new'] = 1, throwsUnsupportedError);
        expect(
          () => (data['values']! as List<Object?>).clear(),
          throwsUnsupportedError,
        );
      });
      document.on('message', 'reader', (delivery) {
        expect(delivery.arguments, [
          42,
          'received',
          {
            'values': [3, null, true],
          },
        ]);
      });
      final dispatched = hub.dispatch('message', args);
      args[0] = -1;
      object['new'] = true;
      values.clear();
      expect(await dispatched, (delivered: 2, failed: 0, skipped: 0));
    },
  );

  test('invalid or oversize payloads are rejected before delivery', () async {
    final document = attach();
    document.on('event', 'listener', (_) => fail('invalid payload delivered'));
    final cycle = <Object?>[];
    cycle.add(cycle);
    for (final value in [
      cycle,
      _NotJson(),
      <Object?, Object?>{1: 'not a string key'},
      double.nan,
      double.infinity,
      9007199254740993,
    ]) {
      await expectLater(
        hub.dispatch('event', [value]),
        throwsA(_error(ChatCardEventError.invalidArgument)),
      );
    }
    Object? deep;
    for (var i = 0; i < 16; i++) {
      deep = [deep];
    }
    for (final value in [
      deep,
      List.filled(1024, false),
      '界' * (ChatCardEventHub.maxPayloadBytes ~/ 3 + 1),
    ]) {
      await expectLater(
        hub.dispatch('event', [value]),
        throwsA(_error(ChatCardEventError.limitExceeded)),
      );
    }
  });

  test(
    'one slow delivery bounds the pending FIFO and preserves its order',
    () async {
      final document = attach();
      final started = Completer<void>();
      final release = Completer<void>();
      final order = <int>[];
      document.on('event', 'listener', (delivery) async {
        final value = delivery.arguments.single! as int;
        order.add(value);
        if (value == 0) {
          started.complete();
          await release.future;
        }
      });
      final active = hub.dispatch('event', [0]);
      await started.future;
      final queued = [
        for (var i = 1; i <= ChatCardEventHub.maxQueued; i++)
          hub.dispatch('event', [i]),
      ];
      await expectLater(
        hub.dispatch('event', [-1]),
        throwsA(_error(ChatCardEventError.limitExceeded)),
      );
      expect(order, [0]);
      release.complete();
      for (final report in await Future.wait([active, ...queued])) {
        expect(report, (delivered: 1, failed: 0, skipped: 0));
      }
      expect(order, List.generate(ChatCardEventHub.maxQueued + 1, (i) => i));
    },
  );

  test('nested dispatch has both a depth and a total budget', () async {
    final document = attach();
    var depth = 0;
    document.on('recursive', 'listener', (delivery) async {
      depth++;
      if (depth <= ChatCardEventHub.maxNestedDepth) {
        expect(await delivery.dispatch('recursive', []), (
          delivered: 1,
          failed: 0,
          skipped: 0,
        ));
      } else {
        await expectLater(
          delivery.dispatch('recursive', []),
          throwsA(_error(ChatCardEventError.limitExceeded)),
        );
      }
    });
    expect(await hub.dispatch('recursive', []), (
      delivered: 1,
      failed: 0,
      skipped: 0,
    ));
    expect(depth, ChatCardEventHub.maxNestedDepth + 1);

    document.on('fanout', 'listener', (delivery) async {
      for (var i = 1; i < ChatCardEventHub.maxDispatchesPerRun; i++) {
        await delivery.dispatch('empty', []);
      }
      await expectLater(
        delivery.dispatch('empty', []),
        throwsA(_error(ChatCardEventError.limitExceeded)),
      );
    });
    expect(await hub.dispatch('fanout', []), (
      delivered: 1,
      failed: 0,
      skipped: 0,
    ));
  });

  test(
    'a callback returning early cannot leave a child running out of order',
    () async {
      final document = attach();
      final childStarted = Completer<void>();
      final release = Completer<void>();
      final order = <String>[];
      document.on('child', 'slow', (_) async {
        childStarted.complete();
        await release.future;
        order.add('child');
      });
      document.on('root', 'spawn', (delivery) {
        unawaited(delivery.dispatch('child', []));
        return expectLater(
          delivery.dispatch('child', []),
          throwsA(_error(ChatCardEventError.limitExceeded)),
        );
      });
      document.on('root', 'tail', (_) => order.add('tail'));
      final root = hub.dispatch('root', []);
      await childStarted.future;
      expect(order, isEmpty);
      release.complete();
      expect(await root, (delivered: 2, failed: 0, skipped: 0));
      expect(order, ['child', 'tail']);
    },
  );

  test(
    'listener errors are isolated and a throwing once stays removed',
    () async {
      final document = attach();
      document.once('event', 'sync', (_) => throw StateError('private'));
      document.on('event', 'async', (_) async => throw StateError('private'));
      final order = <int>[];
      document.on('event', 'tail', (delivery) {
        order.add(delivery.arguments.single! as int);
      });
      expect(await hub.dispatch('event', [1]), (
        delivered: 1,
        failed: 2,
        skipped: 0,
      ));
      expect(await hub.dispatch('event', [2]), (
        delivered: 1,
        failed: 1,
        skipped: 0,
      ));
      expect(order, [1, 2]);
    },
  );

  test(
    'document revocation cancels its queued targets and active descendants',
    () async {
      final source = attach();
      final other = attach();
      final entered = Completer<ChatCardEventDelivery>();
      final lateAck = Completer<void>();
      source.on('event', 'spawn', (delivery) async {
        await delivery.dispatch('child', [], target: other);
      });
      other.on('child', 'pending', (delivery) {
        entered.complete(delivery);
        return lateAck.future;
      });
      var calls = 0;
      other.on('event', 'live', (_) => calls++);
      final active = hub.dispatch('event', []);
      final child = await entered.future;
      final queued = expectLater(
        hub.dispatch('event', [], target: source),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      source.revoke();
      await queued;
      await child.whenClosed;
      expect(child.isCurrent, isFalse);
      expect(await active, (delivered: 1, failed: 0, skipped: 1));
      lateAck.completeError(StateError('late error'));
      await expectLater(
        child.dispatch('event', []),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      expect(await hub.dispatch('event', []), (
        delivered: 1,
        failed: 0,
        skipped: 0,
      ));
      expect(calls, 2);
    },
  );

  test('activation revocation releases active and queued dispatches', () async {
    final document = attach();
    final entered = Completer<ChatCardEventDelivery>();
    final lateAck = Completer<void>();
    final subscription = document.on('event', 'pending', (delivery) {
      entered.complete(delivery);
      return lateAck.future;
    });
    final active = expectLater(
      hub.dispatch('event', []),
      throwsA(_error(ChatCardEventError.unavailable)),
    );
    final delivery = await entered.future;
    final queued = expectLater(
      hub.dispatch('event', []),
      throwsA(_error(ChatCardEventError.unavailable)),
    );
    hub.revoke();
    await Future.wait([active, queued, delivery.whenClosed]);
    expect(delivery.isCurrent, isFalse);
    expect(subscription.stop(), isFalse);
    lateAck.complete();
    expect(attach, throwsA(_error(ChatCardEventError.unavailable)));
  });

  test('guards fail closed before accepting a late acknowledgement', () async {
    var current = true;
    final document = hub.attachDocument(isCurrent: () => current);
    final entered = Completer<ChatCardEventDelivery>();
    final ack = Completer<void>();
    document.on('event', 'pending', (delivery) {
      entered.complete(delivery);
      return ack.future;
    });
    final result = hub.dispatch('event', []);
    final delivery = await entered.future;
    current = false;
    ack.complete();
    expect(await result, (delivered: 0, failed: 0, skipped: 1));
    expect(delivery.isCurrent, isFalse);
    current = true;
    expect(
      () => document.on('event', 'new', (_) {}),
      throwsA(_error(ChatCardEventError.unavailable)),
    );

    var requestCurrent = true;
    attach().on('request', 'invalidates', (_) => requestCurrent = false);
    await expectLater(
      hub.dispatch(
        'request',
        [],
        requestCurrent: () {
          if (!requestCurrent) throw StateError('guard unavailable');
          return true;
        },
      ),
      throwsA(_error(ChatCardEventError.unavailable)),
    );
  });

  test('an activation guard failure revokes the hub permanently', () async {
    var current = true;
    final activation = ChatCardEventHub(
      isCurrent: () {
        if (!current) throw StateError('lost activation');
        return true;
      },
    );
    addTearDown(activation.revoke);
    final document = activation.attachDocument(isCurrent: () => true);
    final subscription = document.on(
      'event',
      'listener',
      (_) => current = false,
    );
    await expectLater(
      activation.dispatch('event', []),
      throwsA(_error(ChatCardEventError.unavailable)),
    );
    current = true;
    expect(subscription.stop(), isFalse);
    await expectLater(
      activation.dispatch('event', []),
      throwsA(_error(ChatCardEventError.unavailable)),
    );
  });

  test(
    'queued and running work are bounded by their original deadlines',
    () async {
      final entered = Completer<ChatCardEventDelivery>();
      final lateAck = Completer<void>();
      final document = attach();
      document.on('blocked', 'listener', (delivery) {
        entered.complete(delivery);
        return lateAck.future;
      });
      var calls = 0;
      document.on('queued', 'listener', (_) => calls++);
      final active = expectLater(
        hub.dispatch('blocked', [], timeout: const Duration(milliseconds: 400)),
        throwsA(_error(ChatCardEventError.deadlineExceeded)),
      );
      final delivery = await entered.future;
      await expectLater(
        hub.dispatch('queued', [], timeout: const Duration(milliseconds: 20)),
        throwsA(_error(ChatCardEventError.deadlineExceeded)),
      );
      await active;
      await delivery.whenClosed;
      expect(delivery.isCurrent, isFalse);
      lateAck.completeError(StateError('timed out'));
      expect(calls, 0);
      expect(await hub.dispatch('queued', []), (
        delivered: 1,
        failed: 0,
        skipped: 0,
      ));
      expect(calls, 1);
    },
  );
}

final class _NotJson {
  Object toJson() => throw StateError('must not call toJson');
}
