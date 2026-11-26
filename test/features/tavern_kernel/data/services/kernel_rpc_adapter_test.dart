// 验证内核 RPC v1 的协商、严格拒绝、取消、opId 幂等与事件顺序。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_rpc_adapter.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_snapshot.dart';

final class _FakeHost implements KernelHostBridge, KernelReadonlyHostBridge {
  KernelSnapshot current = KernelSnapshot(
    revision: 0,
    messages: const [],
    variables: const {
      'chat': <String, Object?>{'count': 1},
    },
  );
  final events = <String>[];
  Completer<void>? gate;
  Completer<void>? writeGate;
  Completer<void>? writeStarted;

  @override
  Set<String> get supportedFeatures => const {
    'state.v1', 'chat.read.v1', 'vars.v1', 'events.v1',
  };

  @override
  Set<String> get supportedMethods => const {
    'session.state', 'state.snapshot', 'state.reset', 'state.flush',
    'chat.get', 'vars.get', 'vars.set', 'events.subscribe',
    'events.unsubscribe', 'events.emit', 'events.emitAndWait',
  };

  @override
  Future<Map<String, Object?>> dispatchRead(
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) async {
    lease.check();
    if (method == 'session.state') {
      return {
        'sessionId': 'session-1',
        'revision': current.revision,
        'updatedAt': '2026-11-26T00:00:00.000Z',
      };
    }
    KernelProtocol.fail(KernelError.unavailable);
  }

  @override
  Future<KernelSnapshot> snapshot({required KernelWriteLease lease}) async {
    lease.check();
    await gate?.future;
    lease.check();
    return current;
  }

  @override
  Future<KernelSnapshot> replaceVariables({required int expectedRevision,
    required String opId, required KernelVariableTarget target,
    required Map<String, Object?> variables, required KernelWriteLease lease}) async {
    writeStarted?.complete();
    await writeGate?.future;
    // 模拟真实宿主在异步存储准备结束后的原子提交点检查租约。
    lease.check();
    if (current.revision != expectedRevision) {
      KernelProtocol.fail(KernelError.stale);
    }
    current = KernelSnapshot(revision: current.revision + 1, messages: current.messages,
      variables: {...current.variables, target.key: variables});
    return current;
  }

  @override
  Future<void> flush(KernelWriteLease lease) async {
    lease.check();
  }

  @override
  Future<void> emit(String event, List<Object?> args, {required bool awaitListeners,
    required KernelWriteLease lease}) async {
    lease.check();
    events.add('$event:${awaitListeners ? 'wait' : 'emit'}:${args.join(',')}');
  }
}

void main() {
  final host = _FakeHost();
  late KernelRpcAdapter adapter;
  var sequence = 0;

  String request(String method, Map<String, Object?> params, {
    int revision = 0,
    String? opId,
    String? id,
  }) => jsonEncode({
    'abi': KernelProtocol.abi,
    'frameId': 'frame1',
    'id': id ?? '${sequence++}',
    'method': method,
    'revision': revision,
    'opId': opId,
    'params': params,
  });

  Future<Map<String, Object?>> send(String method, Map<String, Object?> params, {
    int revision = 0,
    String? opId,
    String? id,
  }) async => jsonDecode(await adapter.receive(request(method, params,
    revision: revision, opId: opId, id: id))) as Map<String, Object?>;

  const coreFeatures = <String>{
    'state.v1', 'chat.read.v1', 'vars.v1', 'events.v1',
  };

  setUp(() {
    host.current = KernelSnapshot(revision: 0, messages: const [], variables: const {
      'chat': <String, Object?>{'count': 1},
    });
    host.events.clear();
    host.gate = null;
    host.writeGate = null;
    host.writeStarted = null;
    sequence = 0;
    adapter = KernelRpcAdapter(host: host, frameId: 'frame1', features: coreFeatures);
  });
  tearDown(() => adapter.dispose());

  Future<void> negotiate() async {
    final result = await send('kernel.negotiate', {
      'abi': KernelProtocol.abi,
      'features': coreFeatures.toList(),
    });
    expect(result['ok'], isTrue);
  }

  test('negotiates the intersecting ABI feature set', () async {
    await negotiate();
    expect(adapter.features, coreFeatures);
  });

  test('rejects wrong ABI, duplicate keys, stale writes and untrusted op ids', () async {
    final badAbi = jsonEncode({'abi': 9, 'id': '1', 'method': 'state.snapshot',
      'frameId': 'frame1', 'revision': 0, 'opId': null, 'params': <String, Object?>{}});
    expect((jsonDecode(await adapter.receive(badAbi)) as Map)['error'], 'invalid');
    final duplicate = '{"abi":1,"frameId":"frame1","id":"x","id":"y","method":"state.snapshot","revision":0,"opId":null,"params":{}}';
    expect((jsonDecode(await adapter.receive(duplicate)) as Map)['error'], 'invalid');
    await negotiate();
    final stale = await send('vars.set', {
      'target': {'type': 'chat', 'messageId': null, 'swipeId': null},
      'variables': {'count': 2},
    }, revision: 4, opId: 'frame1:op:1');
    expect(stale['error'], 'stale');
    final foreign = await send('vars.set', {
      'target': {'type': 'chat', 'messageId': null, 'swipeId': null},
      'variables': {'count': 2},
    }, opId: 'other:op:1');
    expect(foreign['error'], 'invalid');
  });

  test('writes through atomically and returns an idempotent opId acknowledgement', () async {
    await negotiate();
    final params = {
      'target': {'type': 'chat', 'messageId': null, 'swipeId': null},
      'variables': {'count': 2},
    };
    final first = await send('vars.set', params, opId: 'frame1:op:1');
    final retry = await send('vars.set', params, opId: 'frame1:op:1');
    expect(first['ok'], isTrue);
    expect(retry['ok'], isTrue);
    expect(host.current.revision, 1);
    expect(host.current.variables['chat'], {'count': 2});
    final collision = await send('vars.set', {
      'target': params['target']!,
      'variables': {'count': 3},
    }, revision: 0, opId: 'frame1:op:1');
    expect(collision['error'], 'invalid');
  });

  test('serializes subscriptions and emit variants in delivery order', () async {
    await negotiate();
    final sub = await send('events.subscribe', {
      'event': 'th:ordered', 'subscriptionId': 'sub1',
    });
    expect(sub['ok'], isTrue);
    final ordinary = await send('events.emit', {
      'event': 'th:ordered', 'args': ['first'],
    });
    final waited = await send('events.emitAndWait', {
      'event': 'th:ordered', 'args': ['second'],
    });
    expect(ordinary['ok'], isTrue);
    expect(waited['ok'], isTrue);
    expect(host.events, [
      'th:ordered:wait:first',
      'th:ordered:emit:second',
    ]);
    expect(adapter.event('th:ordered', ['third']), contains('"sequence":0'));
  });

  test('cancels queued work and close rejects all renderer requests', () async {
    await negotiate();
    host.gate = Completer<void>();
    final pending = adapter.receive(request('state.snapshot', const {}, id: 'slow'));
    final cancelled = await adapter.receive(request('kernel.cancel', {'id': 'slow'}, id: 'cancel'));
    expect((jsonDecode(cancelled) as Map)['ok'], isTrue);
    expect((jsonDecode(await pending) as Map)['error'], 'unavailable');
    host.gate!.complete();
    final disposalPending = adapter.receive(request('state.snapshot', const {}, id: 'dispose'));
    adapter.dispose();
    expect((jsonDecode(await disposalPending) as Map)['error'], 'unavailable');
  });

  test('capabilities, frame identity and event names cannot escape the narrow bridge', () async {
    adapter.dispose();
    adapter = KernelRpcAdapter(host: host, frameId: 'frame1');
    await negotiate();
    expect((await send('chat.get', const {}))['error'], 'denied');
    expect((await send('net.fetch', {'url': 'https://secret'}))['error'], 'unavailable');
    expect((await send('session.state', {'extra': true}))['error'], 'invalid');
    final foreign = jsonDecode(request('session.state', const {})) as Map<String, Object?>;
    foreign['frameId'] = 'foreign';
    expect((jsonDecode(await adapter.receive(jsonEncode(foreign))) as Map)['error'], 'denied');
    adapter.dispose();
    adapter = KernelRpcAdapter(host: host, frameId: 'frame1', features: coreFeatures);
    await negotiate();
    expect((await send('state.snapshot', {'extra': true}))['error'], 'invalid');
    expect((await send('events.emit', {'event': 'message_sent', 'args': <Object?>[]}))['error'], 'denied');
    expect((await send('events.subscribe', {'event': 'unknown', 'subscriptionId': 's'}))['error'], 'invalid');
  });

  test('cancelled host calls continue occupying bounded execution slots until they exit', () async {
    await negotiate();
    host.gate = Completer<void>();
    final pending = <Future<String>>[];
    for (var index = 0; index < KernelProtocol.maxPending; index++) {
      pending.add(adapter.receive(request('state.snapshot', const {}, id: 'hold:$index')));
    }
    expect((await send('state.snapshot', const {}))['error'], 'limit');
    for (var index = 0; index < KernelProtocol.maxPending; index++) {
      await send('kernel.cancel', {'id': 'hold:$index'});
    }
    final replies = await Future.wait(pending);
    expect(replies.every((reply) => (jsonDecode(reply) as Map)['error'] == 'unavailable'), isTrue);
    host.gate!.complete();
  });

  test('cancelling an in-flight write revokes its lease before the atomic commit', () async {
    await negotiate();
    host.writeGate = Completer<void>();
    host.writeStarted = Completer<void>();
    final writing = send('vars.set', {
      'target': {'type': 'chat', 'messageId': null, 'swipeId': null},
      'variables': {'count': 2},
    }, opId: 'frame1:op:1', id: 'writing');
    await host.writeStarted!.future;
    final cancelled = await send('kernel.cancel', {'id': 'writing'});
    expect((cancelled['result'] as Map)['cancelled'], isTrue);
    expect((await writing)['error'], 'unavailable');
    host.writeGate!.complete();
    expect((await send('state.flush', const {}))['ok'], isTrue);
    expect(host.current.revision, 0);
    expect(host.current.variables['chat'], {'count': 1});
  });

  test('pushes filter by capabilities and patch requires the current base revision', () async {
    expect(adapter.snapshotMessage(host.current), isNull);
    await negotiate();
    final initial = jsonDecode(adapter.snapshotMessage(host.current)!) as Map;
    expect(initial['kind'], 'state.snapshot');
    final next = KernelSnapshot(revision: 1, messages: const [], variables: const {
      'chat': <String, Object?>{'count': 2},
    });
    final patch = jsonDecode(adapter.patchMessage(baseRevision: 0, snapshot: next)!) as Map;
    expect(patch['baseRevision'], 0);
    expect(patch['checksum'], next.checksum);
    expect(() => adapter.patchMessage(baseRevision: 0, snapshot: next), throwsA(isA<KernelFailure>()));
    expect(adapter.event('message_received', const []), isNull);
    adapter.dispose();
    expect(adapter.resetMessage(), isNull);
  });
}
