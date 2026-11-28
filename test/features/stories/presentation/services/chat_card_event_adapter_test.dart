// 验证事件请求的文档绑定、监听顺序、可信事件边界及回执撤销。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_event_adapter.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_event_hub.dart';

void main() {
  test(
    'emit queues immediately; emitAndWait waits for each ordered ACK',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame-a');
      await rig.subscribe(doc, 'tail');
      await rig.subscribe(doc, 'once', once: true, order: 'first');
      await rig.subscribe(doc, 'keep');
      await rig.subscribe(doc, 'tail', once: true, order: 'last');
      final value = <Object?>[
        7,
        {'word': 'fake'},
      ];
      expect(await rig.emit(doc, args: value), {'queued': true});
      final once = await rig.delivery(0);
      value.clear();
      expect(once.document, doc);
      expect(once.event, 'custom');
      expect(once.listenerId, 'once');
      expect(once.args, [
        7,
        {'word': 'fake'},
      ]);
      expect(once.isCurrent(), isTrue);
      expect(await rig.unsubscribe(doc, 'once'), isFalse);
      expect(rig.deliveries, hasLength(1));
      expect(await rig.ack(doc, once), isTrue);
      final keep = await rig.delivery(1);
      expect(keep.listenerId, 'keep');
      expect(await rig.unsubscribe(doc, 'tail'), isTrue);
      expect(await rig.ack(doc, keep), isTrue);

      var completed = false;
      final wait = rig
          .emit(doc, wait: true)
          .whenComplete(() => completed = true);
      final next = await rig.delivery(2);
      expect(next.listenerId, 'keep');
      expect(next.eventId, isNot(keep.eventId));
      expect(completed, isFalse);
      expect(await rig.ack(doc, next), isTrue);
      expect(await wait, {'delivered': 1, 'failed': 0, 'skipped': 0});
      expect(await rig.emit(doc, wait: true, event: 'empty'), {
        'delivered': 0,
        'failed': 0,
        'skipped': 0,
      });
    },
  );

  test(
    'listener identity and custom emits stay in the authenticated document',
    () async {
      final rig = _Rig();
      final first = rig.attach('frame-a');
      final second = rig.attach('frame-b');
      await rig.subscribe(first, 'same');
      await rig.subscribe(second, 'same');
      final wait = rig.emit(first, wait: true);
      final delivery = await rig.delivery(0);
      expect(delivery.document, first);
      expect(
        rig.adapter.acknowledge(second, eventId: delivery.eventId, ok: true),
        isFalse,
      );
      await expectLater(
        rig.ack(second, delivery),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      await expectLater(
        rig.call(second, 'event.unsubscribe', {
          'event': 'custom',
          'listenerId': 'same',
          'documentUrl': first.documentUrl,
        }),
        throwsA(_error(ChatCardEventError.invalidArgument)),
      );
      final wrongNonce = _identity(
        frame: first.frameId,
        version: 2,
        url: first.documentUrl,
      );
      await expectLater(
        rig.unsubscribe(wrongNonce, 'same'),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      expect(await rig.ack(first, delivery), isTrue);
      expect(await wait, {'delivered': 1, 'failed': 0, 'skipped': 0});
      expect(rig.deliveries, hasLength(1));
      await expectLater(
        rig.ack(first, delivery),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      expect(await rig.unsubscribe(first, 'same'), isTrue);
      expect(await rig.unsubscribe(second, 'same'), isTrue);
    },
  );

  test(
    'only host can deliver reserved lifecycle names and configured events',
    () async {
      final rig = _Rig(hostEvents: const ['ownerCommitted']);
      final doc = rig.attach('frame');
      const reserved = [
        'generation_started',
        'js_generation_ended',
        'iframe_events.GENERATION_REQUESTED',
        'tavern_events.CHAT_CHANGED',
        'chat_id_changed',
        'USER_MESSAGE_RENDERED',
        'streamTokenReceivedIncrementally',
        'ownerCommitted',
      ];
      for (final event in reserved) {
        await rig.subscribe(doc, 'observer', event: event);
        await expectLater(
          rig.emit(doc, event: event),
          throwsA(_error(ChatCardEventError.unavailable)),
        );
        await expectLater(
          rig.emit(doc, wait: true, event: event),
          throwsA(_error(ChatCardEventError.unavailable)),
        );
      }
      expect(rig.deliveries, isEmpty);
      await expectLater(
        rig.adapter.dispatchHost('custom', []),
        throwsA(_error(ChatCardEventError.invalidArgument)),
      );
      final dispatch = rig.adapter.dispatchHost('generation_started', [
        4,
      ], target: doc);
      final delivery = await rig.delivery(0);
      expect(delivery.event, 'generation_started');
      expect(delivery.args, [4]);
      expect(
        rig.adapter.acknowledge(doc, eventId: delivery.eventId, ok: true),
        isTrue,
      );
      expect(await dispatch, (delivered: 1, failed: 0, skipped: 0));
    },
  );

  test('invalid payloads cannot report queue admission', () async {
    final rig = _Rig();
    final doc = rig.attach('frame');
    await rig.subscribe(doc, 'observer');
    await expectLater(
      rig.emit(doc, args: [double.nan]),
      throwsA(_error(ChatCardEventError.invalidArgument)),
    );
    await expectLater(
      rig.emit(doc, args: ['x' * ChatCardEventHub.maxPayloadBytes]),
      throwsA(_error(ChatCardEventError.limitExceeded)),
    );
    expect(rig.deliveries, isEmpty);
  });

  test(
    'cancelled subscription admission removes only the new handle',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame');
      await rig.subscribe(doc, 'existing');
      for (final listenerId in ['new', 'existing']) {
        final identity = rig.nativeRequest(doc);
        await expectLater(
          rig.leases.run(
            identity,
            isCurrent: () => true,
            dispatch: (lease) async {
              final result = await rig.adapter.dispatch(
                'event.subscribe',
                {'event': 'custom', 'listenerId': listenerId},
                identity: identity,
                lease: lease,
              );
              rig.leases.revoke(
                identity,
                CompatibilityScriptRevocation.cancelled,
              );
              return result;
            },
          ),
          throwsA(isA<CompatibilityScriptLeaseRejection>()),
        );
      }
      expect(await rig.unsubscribe(doc, 'new'), isFalse);
      expect(await rig.unsubscribe(doc, 'existing'), isTrue);
    },
  );

  test('negative and missing ACKs fail and release the delivery', () async {
    final rig = _Rig(ackTimeout: const Duration(milliseconds: 300));
    final doc = rig.attach('frame');
    await rig.subscribe(doc, 'observer');
    final negative = expectLater(
      rig.emit(doc, wait: true),
      throwsA(_error(ChatCardEventError.deliveryFailed)),
    );
    final first = await rig.delivery(0);
    expect(await rig.ack(doc, first, ok: false), isTrue);
    await negative;
    await first.whenClosed;
    expect(first.isCurrent(), isFalse);

    final deadline = expectLater(
      rig.emit(doc, wait: true),
      throwsA(_error(ChatCardEventError.deliveryFailed)),
    );
    final second = await rig.delivery(1);
    await second.whenClosed;
    await deadline;
    expect(second.isCurrent(), isFalse);
    expect(
      rig.adapter.acknowledge(doc, eventId: second.eventId, ok: true),
      isFalse,
    );

    final recovery = rig.emit(doc, wait: true);
    final third = await rig.delivery(2);
    expect(await rig.ack(doc, third), isTrue);
    expect(await recovery, {'delivered': 1, 'failed': 0, 'skipped': 0});
  });

  test(
    'transport failure cannot become a successful acknowledgement',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame');
      await rig.subscribe(doc, 'observer');
      rig.failTransport = true;
      await expectLater(
        rig.emit(doc, wait: true),
        throwsA(_error(ChatCardEventError.deliveryFailed)),
      );
      final delivery = await rig.delivery(0);
      await delivery.whenClosed;
      expect(delivery.isCurrent(), isFalse);
      expect(
        rig.adapter.acknowledge(doc, eventId: delivery.eventId, ok: true),
        isFalse,
      );
    },
  );

  test(
    'native request cancellation interrupts the listener and skips its tail',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame');
      await rig.subscribe(doc, 'pending');
      await rig.subscribe(doc, 'tail');
      final request = rig.nativeRequest(doc);
      final rejected = expectLater(
        rig.run(request, 'event.emitAndWait', {'event': 'custom', 'args': []}),
        throwsA(
          isA<CompatibilityScriptLeaseRejection>().having(
            (error) => error.code,
            'code',
            'timeout',
          ),
        ),
      );
      final delivery = await rig.delivery(0);
      rig.leases.revoke(request, CompatibilityScriptRevocation.timeout);
      await delivery.whenClosed;
      await rejected;
      expect(delivery.isCurrent(), isFalse);
      expect(rig.deliveries, hasLength(1));
      expect(
        rig.adapter.acknowledge(doc, eventId: delivery.eventId, ok: true),
        isFalse,
      );
    },
  );

  test(
    'rebuild drops active and queued work even after emit has returned',
    () async {
      final rig = _Rig();
      final old = rig.attach('frame');
      await rig.subscribe(old, 'pending');
      expect(await rig.emit(old), {'queued': true});
      final delivery = await rig.delivery(0);
      expect(await rig.emit(old), {'queued': true});
      final replacement = _identity(frame: old.frameId, version: 2);
      expect(
        () => rig.adapter.attachDocument(replacement, isCurrent: () => true),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      rig.adapter.revokeDocument(old);
      rig.adapter.attachDocument(replacement, isCurrent: () => true);
      rig.adapter.revokeDocument(old);
      await delivery.whenClosed;
      expect(delivery.isCurrent(), isFalse);
      expect(
        rig.adapter.acknowledge(
          replacement,
          eventId: delivery.eventId,
          ok: true,
        ),
        isFalse,
      );
      await expectLater(
        rig.subscribe(old, 'late'),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      await rig.subscribe(replacement, 'new');
      final wait = rig.emit(replacement, wait: true);
      final newDelivery = await rig.delivery(1);
      expect(newDelivery.document, replacement);
      expect(newDelivery.listenerId, 'new');
      expect(await rig.ack(replacement, newDelivery), isTrue);
      expect(await wait, {'delivered': 1, 'failed': 0, 'skipped': 0});
      expect(rig.deliveries, hasLength(2));
    },
  );

  test(
    'stale guard rejects even otherwise correctly addressed receipts',
    () async {
      final rig = _Rig();
      var current = true;
      final doc = rig.attach('frame', isCurrent: () => current);
      await rig.subscribe(doc, 'observer');
      final rejected = expectLater(
        rig.emit(doc, wait: true),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      final delivery = await rig.delivery(0);
      current = false;
      expect(
        rig.adapter.acknowledge(doc, eventId: delivery.eventId, ok: true),
        isFalse,
      );
      await delivery.whenClosed;
      await rejected;
    },
  );

  test(
    'disposal closes active deliveries and permanently prevents reuse',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame');
      await rig.subscribe(doc, 'pending');
      final rejected = expectLater(
        rig.emit(doc, wait: true),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
      final delivery = await rig.delivery(0);
      rig.adapter.dispose();
      await delivery.whenClosed;
      await rejected;
      expect(delivery.isCurrent(), isFalse);
      expect(
        () => rig.adapter.attachDocument(doc, isCurrent: () => true),
        throwsA(_error(ChatCardEventError.unavailable)),
      );
    },
  );

  test(
    'a callback may queue another event without waiting on its own ACK',
    () async {
      final rig = _Rig();
      final doc = rig.attach('frame');
      await rig.subscribe(doc, 'root');
      await rig.subscribe(doc, 'child', event: 'next');
      final root = rig.emit(doc, wait: true);
      final delivery = await rig.delivery(0);
      await expectLater(
        rig.emit(doc, wait: true, event: 'next'),
        throwsA(_error(ChatCardEventError.reentrantDispatch)),
      );
      expect(await rig.emit(doc, event: 'next'), {'queued': true});
      expect(rig.deliveries, hasLength(1));
      expect(await rig.ack(doc, delivery), isTrue);
      expect(await root, {'delivered': 1, 'failed': 0, 'skipped': 0});
      final child = await rig.delivery(1);
      expect(child.listenerId, 'child');
      expect(await rig.ack(doc, child), isTrue);
    },
  );
}

Matcher _error(ChatCardEventError code) =>
    isA<ChatCardEventException>().having((error) => error.code, 'code', code);

ChatCardEventDocumentIdentity _identity({
  required String frame,
  int version = 1,
  String? url,
}) => (
  sessionId: 'fake-session',
  epoch: 1,
  generation: 1,
  frameId: frame,
  documentUrl: url ?? 'https://fake.invalid/$frame/$version',
  revision: 1,
  documentLeaseId: '$version'.padLeft(48, 'a'),
);

final class _Rig {
  _Rig({
    List<String> hostEvents = const [],
    Duration ackTimeout = const Duration(seconds: 2),
  }) {
    adapter = ChatCardEventAdapter(
      sessionId: 'fake-session',
      epoch: 1,
      isCurrent: () => true,
      deliver: (packet) {
        deliveries.add(packet);
        _arrived.complete();
        _arrived = Completer<void>();
        if (failTransport) throw StateError('fake unavailable transport');
      },
      hostEvents: hostEvents,
      ackTimeout: ackTimeout,
    );
    addTearDown(() {
      adapter.dispose();
      leases.revokeAll(CompatibilityScriptRevocation.closed);
    });
  }

  late final ChatCardEventAdapter adapter;
  final leases = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
  final deliveries = <ChatCardEventTransportDelivery>[];
  Completer<void> _arrived = Completer<void>();
  int _nextRequest = 0;
  bool failTransport = false;

  ChatCardEventDocumentIdentity attach(
    String frame, {
    bool Function()? isCurrent,
  }) {
    final doc = _identity(frame: frame);
    adapter.attachDocument(doc, isCurrent: isCurrent ?? () => true);
    return doc;
  }

  Future<ChatCardEventTransportDelivery> delivery(int index) async {
    while (deliveries.length <= index) {
      await _arrived.future;
    }
    return deliveries[index];
  }

  CompatibilityScriptIdentity nativeRequest(
    ChatCardEventDocumentIdentity doc,
  ) => (
    sessionId: doc.sessionId,
    epoch: doc.epoch,
    generation: doc.generation,
    frameId: doc.frameId,
    documentUrl: doc.documentUrl,
    revision: doc.revision,
    requestId: ++_nextRequest,
    requestLeaseId: _nextRequest.toRadixString(16).padLeft(48, '0'),
    documentLeaseId: doc.documentLeaseId,
  );

  Future<Object?> run(
    CompatibilityScriptIdentity identity,
    String method,
    Map<String, Object?> params,
  ) async {
    Object? adapterError;
    StackTrace? adapterStack;
    try {
      return await leases.run(
        identity,
        isCurrent: () => true,
        dispatch: (lease) async {
          try {
            return await adapter.dispatch(
              method,
              params,
              identity: identity,
              lease: lease,
            );
          } catch (error, stack) {
            adapterError = error;
            adapterStack = stack;
            rethrow;
          }
        },
      );
    } on CompatibilityScriptLeaseRejection catch (error) {
      // Recover the adapter's error for local assertions only. Production
      // intentionally sanitizes host errors at the native request boundary.
      final cause = adapterError;
      if (error.code == 'unavailable' && cause != null) {
        Error.throwWithStackTrace(cause, adapterStack!);
      }
      rethrow;
    }
  }

  Future<Object?> call(
    ChatCardEventDocumentIdentity doc,
    String method,
    Map<String, Object?> params,
  ) => run(nativeRequest(doc), method, params);

  Future<Object?> subscribe(
    ChatCardEventDocumentIdentity doc,
    String listenerId, {
    String event = 'custom',
    bool once = false,
    String? order,
  }) => call(doc, 'event.subscribe', {
    'event': event,
    'listenerId': listenerId,
    'once': once,
    'order': ?order,
  });

  Future<Object?> unsubscribe(ChatCardEventDocumentIdentity doc, String id) =>
      call(doc, 'event.unsubscribe', {'event': 'custom', 'listenerId': id});

  Future<Object?> emit(
    ChatCardEventDocumentIdentity doc, {
    String event = 'custom',
    List<Object?> args = const [],
    bool wait = false,
  }) => call(doc, wait ? 'event.emitAndWait' : 'event.emit', {
    'event': event,
    'args': args,
  });

  Future<Object?> ack(
    ChatCardEventDocumentIdentity doc,
    ChatCardEventTransportDelivery packet, {
    bool ok = true,
  }) => call(doc, 'event.ack', {'eventId': packet.eventId, 'ok': ok});
}
