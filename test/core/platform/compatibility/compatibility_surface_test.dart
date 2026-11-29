// 验证兼容面的会话租约、原生命令和可撤销的脚本请求。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$compatibilitySurfaceViewType/23');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const document = '<html><head></head><body>offline</body></html>';

  CompatibilityProjection projection() => CompatibilityProjection(
    messages: [CompatibilityMessage(id: 'message-1', text: document)],
  );

  CompatibilitySurface surface(String sessionId) => CompatibilitySurface(
    sessionId: sessionId,
    epoch: 1,
    projection: projection(),
    assets: CompatibilityAssets(),
    isCurrent: () => true,
  );

  Future<dynamic> native(String method, Object arguments) async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      response.complete,
    );
    final bytes = await response.future;
    return bytes == null ? null : channel.codec.decodeEnvelope(bytes);
  }

  Map<String, Object?> scriptRequest({
    int requestId = 1,
    int revision = 1,
    String url = 'ticket-1',
    String documentLeaseId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  }) => {
    'sessionId': 'leased-script',
    'epoch': 1,
    'generation': 1,
    'id': 'message-1',
    'messageIndex': 3,
    'selection': 0,
    'documentUrl': url,
    'revision': revision,
    'requestId': requestId,
    'requestLeaseId': requestId.toRadixString(16).padLeft(48, '0'),
    'documentLeaseId': documentLeaseId,
    'method': 'vars.set',
    'params': <String, Object?>{},
  };

  Future<void> readyScriptSurface(CompatibilitySurface host) async {
    expect(await host.attach(23), isTrue);
    await native('state', {
      'sessionId': host.sessionId,
      'epoch': host.epoch,
      'generation': 1,
      'state': 'ready',
    });
  }

  CompatibilityProjection scriptProjection([String text = document]) =>
      CompatibilityProjection(
        messages: [
          CompatibilityMessage(id: 'message-1', text: text, messageIndex: 3),
        ],
      );

  CompatibilitySurface leasedSurface(
    CompatibilityLeasedScriptRequest handler, {
    Set<String> enabledScriptMethods = const {},
  }) {
    final host = CompatibilitySurface(
      sessionId: 'leased-script',
      epoch: 1,
      projection: scriptProjection(),
      assets: CompatibilityAssets(),
      isCurrent: () => true,
      buildBridgeScript: () => 'void 0;',
      onLeasedScriptRequest: handler,
      enabledScriptMethods: enabledScriptMethods,
    );
    addTearDown(host.dispose);
    return host;
  }

  Matcher scriptError(String code) => throwsA(
    isA<PlatformException>().having((error) => error.code, 'code', code),
  );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'claims one surface per session and releases the lease on dispose',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async => true);
      final first = surface('session');
      final second = surface('session');
      expect(await first.attach(23), isTrue);
      expect(await second.attach(23), isFalse);
      expect(second.failure, isNotNull);
      first.dispose();
      expect(await second.attach(23), isTrue);
      second.dispose();
    },
  );

  test('scopes render commands and validates fake mirror responses', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'readFakeMirror') {
        return {'mode': 'offline', 'counter': 1, 'messageCount': 1};
      }
      return true;
    });
    final host = surface('mirror-session');
    expect(await host.attach(23), isTrue);
    final envelope = <String, Object>{
      'sessionId': 'mirror-session',
      'epoch': 1,
      'generation': 1,
    };
    await native('state', {...envelope, 'state': 'ready'});
    final start = calls.single.arguments as Map;
    expect(start['sessionId'], 'mirror-session');
    expect(start['frames'], [
      {
        'id': 'message-1',
        'document': document,
        'selection': 0,
        'variables': '{}',
      },
    ]);
    expect(await host.destroyFrame('unknown'), isFalse);
    final mirror = await host.readFakeMirror('message-1');
    expect(mirror, isNull);
    expect(calls.last.method, 'start');
    host.dispose();
  });

  test('stale generations invalidate delayed host results', () async {
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'measureFrame') {
        return pending.future;
      }
      return true;
    });
    final host = surface('generation-session');
    expect(await host.attach(23), isTrue);
    await native('state', {
      'sessionId': 'generation-session',
      'epoch': 1,
      'generation': 1,
      'state': 'ready',
    });
    final measurement = host.measureFrame('message-1');
    host.detach();
    pending.complete({'height': 300, 'viewportHeight': 700});
    expect(await measurement, isNull);
    host.dispose();
  });

  test(
    'unavailable channels and invalid native replies stay classified',
    () async {
      final unavailable = surface('unavailable-session');
      expect(await unavailable.attach(23), isFalse);
      expect(unavailable.failure, CompatibilityIssue.unavailable);
      unavailable.dispose();

      messenger.setMockMethodCallHandler(channel, (_) async => 'unexpected');
      final invalid = surface('invalid-session');
      expect(await invalid.attach(23), isFalse);
      expect(invalid.failure, CompatibilityIssue.failed);
      invalid.dispose();
    },
  );

  for (final (code, issue) in [
    ('busy', CompatibilityIssue.busy),
    ('unavailable', CompatibilityIssue.unavailable),
    ('input_too_large', CompatibilityIssue.inputTooLarge),
    ('invalid_input', CompatibilityIssue.invalidInput),
    ('renderer_gone', CompatibilityIssue.rendererGone),
    ('unknown', CompatibilityIssue.failed),
  ]) {
    test(
      'start error $code stays classified and can recover after detach',
      () async {
        final host = surface('recover-$code');
        addTearDown(host.dispose);
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: code, message: 'private document');
        });
        expect(await host.attach(23), isFalse);
        expect(host.failure, issue);
        host.detach();
        messenger.setMockMethodCallHandler(channel, (_) async => true);
        expect(await host.attach(23), isTrue);
        expect(host.failure, isNull);
      },
    );
  }

  test(
    'late projection failure cannot poison a newly attached generation',
    () async {
      final host = surface('sync-recovery');
      addTearDown(host.dispose);
      final entered = Completer<void>();
      final oldSync = Completer<Object?>();
      final starts = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') starts.add(call.arguments as Map);
        if (call.method == 'syncProjection') {
          entered.complete();
          return oldSync.future;
        }
        return true;
      });
      expect(await host.attach(23), isTrue);
      await native('state', {...starts.last, 'state': 'ready'});
      final update = host.replaceProjection(
        CompatibilityProjection(
          messages: [
            CompatibilityMessage(
              id: 'message-1',
              text: '<html><body>new</body></html>',
            ),
          ],
        ),
      );
      await entered.future;
      host.detach();
      expect(await host.attach(23), isTrue);
      await native('state', {...starts.last, 'state': 'ready'});
      oldSync.completeError(PlatformException(code: 'renderer_gone'));
      expect(await update, isFalse);
      expect(host.state.value, CompatibilitySurfaceState.ready);
      expect(host.failure, isNull);
    },
  );

  test(
    'detach permits new start while old native start is unresolved',
    () async {
      final host = surface('start-recovery');
      addTearDown(host.dispose);
      final entered = Completer<void>();
      final oldStart = Completer<Object?>();
      var starts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start' && starts++ == 0) {
          entered.complete();
          return oldStart.future;
        }
        return true;
      });
      final first = host.attach(23);
      await entered.future;
      host.detach();
      expect(await host.attach(23), isTrue);
      oldStart.completeError(PlatformException(code: 'failed'));
      expect(await first, isFalse);
      expect(host.state.value, CompatibilitySurfaceState.loading);
      expect(host.failure, isNull);
    },
  );

  test(
    'script requests use the current frame and stale replies are denied',
    () async {
      final entered = Completer<void>();
      final reply = Completer<Object?>();
      late bool Function() requestCurrent;
      late Map scope;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') scope = call.arguments as Map;
        return true;
      });
      final host = CompatibilitySurface(
        sessionId: 'script-session',
        epoch: 1,
        projection: CompatibilityProjection(
          messages: [
            CompatibilityMessage(
              id: 'message-1',
              text: document,
              messageIndex: 3,
            ),
          ],
        ),
        assets: CompatibilityAssets(),
        isCurrent: () => true,
        buildBridgeScript: () => 'void 0;',
        onScriptRequest: (frame, documentId, method, params, current) async {
          expect(frame.messageIndex, 3);
          expect(documentId, 'ticket-1');
          expect(method, 'vars.set');
          expect(params, {'expectedRevision': 2});
          expect(current(), isTrue);
          requestCurrent = current;
          entered.complete();
          return reply.future;
        },
      );
      addTearDown(host.dispose);
      expect(await host.attach(23), isTrue);
      expect(scope['scriptsEnabled'], isTrue);
      expect(scope['bridgeScript'], 'void 0;');
      final request = {
        ...scriptRequest(),
        'sessionId': 'script-session',
        'params': {'expectedRevision': 2},
      };
      await expectLater(
        native('scriptRequest', {...request, 'messageIndex': 2}),
        throwsA(isA<PlatformException>()),
      );
      final pending = native('scriptRequest', request);
      final rejection = expectLater(pending, scriptError('stale'));
      await entered.future;
      host.detach();
      expect(requestCurrent(), isFalse);
      await rejection;
      reply.complete({'revision': 3});
    },
  );

  test('only an exact native timeout revokes a pending host request', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    final entered = Completer<CompatibilityScriptLease>();
    final reply = Completer<Object?>();
    final host = leasedSurface((_, _, _, _, lease) {
      entered.complete(lease);
      return reply.future;
    });
    await readyScriptSurface(host);
    final request = scriptRequest();
    final pending = expectLater(
      native('scriptRequest', request),
      scriptError('timeout'),
    );
    final lease = await entered.future;
    for (final (key, value) in <(String, Object)>[
      ('sessionId', 'different'),
      ('epoch', 2),
      ('generation', 2),
      ('id', 'different'),
      ('revision', 2),
      ('documentUrl', 'other-ticket'),
      ('requestId', 2),
      ('requestId', 1.0),
      ('requestLeaseId', '1'.padLeft(48, '1')),
      ('documentLeaseId', 'b'.padLeft(48, 'b')),
      ('reason', 'fake'),
    ]) {
      await native('scriptRequestRevoked', {
        ...request,
        'reason': 'timeout',
        key: value,
      });
      expect(lease.isCurrent(), isTrue, reason: key);
    }
    await native('scriptRequestRevoked', {...request, 'reason': 'timeout'});
    expect(lease.isCurrent(), isFalse);
    expect(await lease.ended, CompatibilityScriptRevocation.timeout);
    await pending;
    reply.completeError(StateError('late host error'));
  });

  test('rebuild retires the old document at the same revision', () async {
    final rebuildAck = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'rebuildFrame') return rebuildAck.future;
      return true;
    });
    final leases = <CompatibilityScriptLease>[];
    final replies = <Completer<Object?>>[];
    final host = leasedSurface((_, _, _, _, lease) {
      leases.add(lease);
      final reply = Completer<Object?>();
      replies.add(reply);
      return reply.future;
    });
    await readyScriptSurface(host);
    final old = scriptRequest();
    final revoked = expectLater(
      native('scriptRequest', old),
      scriptError('stale'),
    );
    expect(leases.single.isCurrent(), isTrue);
    final rebuild = host.rebuildFrame('message-1');
    expect(leases.single.isCurrent(), isFalse);
    await revoked; // 原生命令和旧宿主任务尚未结束。
    final next = scriptRequest(
      requestId: 4,
      url: 'ticket-2',
      documentLeaseId: 'b'.padLeft(48, 'b'),
    );
    await expectLater(
      native('scriptRequest', {...next, 'requestId': 2}),
      scriptError('stale'),
    );
    rebuildAck.complete(true);
    expect(await rebuild, isTrue);
    await expectLater(
      native('scriptRequest', {...old, 'requestId': 3}),
      scriptError('stale'),
    );
    final result = native('scriptRequest', next);
    expect(leases, hasLength(2));
    await native('scriptRequestRevoked', {
      ...old,
      'requestId': next['requestId'],
      'requestLeaseId': next['requestLeaseId'],
      'reason': 'cancelled',
    });
    expect(leases.last.isCurrent(), isTrue);
    replies.first.complete('old result');
    replies.last.complete('new result');
    expect(await result, 'new result');
    expect(await leases.last.ended, isNull);
  });

  test(
    'projection update revokes leases and ignores an older frame ACK',
    () async {
      final oldAck = Completer<Object?>();
      final newAck = Completer<Object?>();
      var rebuilds = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'rebuildFrame') {
          return rebuilds++ == 0 ? oldAck.future : newAck.future;
        }
        return true;
      });
      final reply = Completer<Object?>();
      late CompatibilityScriptLease lease;
      final host = leasedSurface((_, _, _, _, value) {
        lease = value;
        return reply.future;
      });
      await readyScriptSurface(host);
      final pending = expectLater(
        native('scriptRequest', scriptRequest()),
        scriptError('stale'),
      );
      expect(await host.replaceProjection(scriptProjection()), isTrue);
      expect(lease.isCurrent(), isTrue);
      expect(
        await host.replaceProjection(
          scriptProjection('<html><body>changed</body></html>'),
        ),
        isTrue,
      );
      expect(lease.isCurrent(), isFalse);
      await pending;
      reply.complete(null);
      // 旧命令发出后再更新投影，使两个命令处于不同版本。
      final oldRebuild = host.rebuildFrame('message-1');
      expect(
        await host.replaceProjection(
          scriptProjection('<html><body>newer</body></html>'),
        ),
        isTrue,
      );
      final newRebuild = host.rebuildFrame('message-1');
      oldAck.complete(true);
      expect(await oldRebuild, isFalse);
      await expectLater(
        native('scriptRequest', scriptRequest(requestId: 2, revision: 3)),
        scriptError('stale'),
      );
      newAck.complete(true);
      expect(await newRebuild, isTrue);
    },
  );

  test('destroy closes admission until a document is rebuilt', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    final reply = Completer<Object?>();
    late CompatibilityScriptLease lease;
    final host = leasedSurface((_, _, _, _, value) {
      lease = value;
      return reply.future;
    });
    await readyScriptSurface(host);
    final pending = expectLater(
      native('scriptRequest', scriptRequest()),
      scriptError('stale'),
    );
    expect(await host.destroyFrame('message-1'), isTrue);
    expect(await lease.ended, CompatibilityScriptRevocation.stale);
    await pending;
    await expectLater(
      native('scriptRequest', scriptRequest(requestId: 2)),
      scriptError('stale'),
    );
    reply.complete(null);
  });

  for (final (terminate, reason) in [
    (false, CompatibilityScriptRevocation.unavailable),
    (true, CompatibilityScriptRevocation.closed),
  ]) {
    test('surface ${reason.name} revokes before host completion', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      final reply = Completer<Object?>();
      late CompatibilityScriptLease lease;
      final host = leasedSurface((_, _, _, _, value) {
        lease = value;
        return reply.future;
      });
      await readyScriptSurface(host);
      final request = scriptRequest();
      final pending = expectLater(
        native('scriptRequest', request),
        scriptError(reason.name),
      );
      if (terminate) {
        host.dispose();
      } else {
        await native('state', {...request, 'state': 'failed'});
      }
      expect(await lease.ended, reason);
      await pending;
      reply.complete(null);
    });
  }

  test(
    'generation, slash and cancellation are unavailable by default',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      var calls = 0;
      final host = leasedSurface((_, _, _, _, _) async => ++calls);
      await readyScriptSurface(host);
      for (final method in [
        'generate.start',
        'generate.raw',
        'generate.cancel',
        'slash.trigger',
      ]) {
        await expectLater(
          native('scriptRequest', {...scriptRequest(), 'method': method}),
          scriptError('unavailable'),
        );
      }
      expect(calls, 0);
    },
  );

  test('legacy callback cannot opt into work needing revocation', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    var calls = 0;
    final host = CompatibilitySurface(
      sessionId: 'leased-script',
      epoch: 1,
      projection: scriptProjection(),
      assets: CompatibilityAssets(),
      isCurrent: () => true,
      buildBridgeScript: () => 'void 0;',
      enabledScriptMethods: {
        'generate.start',
        'generate.raw',
        'generate.cancel',
      },
      onScriptRequest: (_, _, _, _, _) async => ++calls,
    );
    addTearDown(host.dispose);
    expect(host.enabledScriptMethods, isEmpty);
    await readyScriptSurface(host);
    await expectLater(
      native('scriptRequest', {...scriptRequest(), 'method': 'generate.raw'}),
      scriptError('unavailable'),
    );
    expect(calls, 0);
    expect(await native('scriptRequest', scriptRequest()), 1);
  });

  test(
    'only explicitly negotiated known methods dispatch with native identity',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      final enabled = {
        'generate.raw',
        'generate.cancel',
        'state.persist',
        'generation.start',
        'unknown.method',
        'slash.trigger',
      };
      final calls = <String>[];
      final host = leasedSurface((_, _, method, params, lease) async {
        calls.add(method);
        expect(lease.identity.sessionId, 'leased-script');
        expect(lease.identity.documentUrl, 'ticket-1');
        expect(lease.identity.documentLeaseId, 'a' * 48);
        expect(lease.identity.requestLeaseId, isNot(params['requestLeaseId']));
        expect(lease.remainingTime, greaterThan(Duration.zero));
        expect(
          lease.remainingTime,
          lessThanOrEqualTo(const Duration(milliseconds: 5000)),
        );
        return method;
      }, enabledScriptMethods: enabled);
      enabled.add('generate.start');
      expect(host.enabledScriptMethods, {
        'generate.raw',
        'generate.cancel',
        'state.persist',
        'generation.start',
        'slash.trigger',
      });
      expect(
        () => host.enabledScriptMethods.add('generate.start'),
        throwsUnsupportedError,
      );
      expect(CompatibilitySurface.optionalScriptMethods, {
        'state.persist': 'state.persist',
        'chat.messages.set': 'chat.messages.set',
        'chat.messages.create': 'chat.messages.create',
        'chat.messages.delete': 'chat.messages.delete',
        'chat.messages.rotate': 'chat.messages.rotate',
        'vars.replace': 'vars.replace',
        'resource.worldbook.get': 'resource.worldbook.get',
        'resource.worldbook.replace': 'resource.worldbook.replace',
        'resource.worldbook.entries': 'resource.worldbook.entries',
        'resource.worldbook.settings': 'resource.worldbook.settings',
        'resource.worldbook.character': 'resource.worldbook.character',
        'commands.execute': 'commands.execute',
        'generation.start': 'generation.start',
        'generation.raw': 'generation.raw',
        'generation.cancel': 'generation.cancel',
        'storage.entries.set': 'storage.entries.set',
        'storage.entries.remove': 'storage.entries.remove',
        'storage.entries.clear': 'storage.entries.clear',
        'storage.entries.reset': 'storage.entries.reset',
        'generate.start': 'generation.start',
        'generate.raw': 'generation.raw',
        'generate.cancel': 'generation.cancel',
        'slash.trigger': 'commands.execute',
      });
      await readyScriptSurface(host);
      for (final method in [
        'generate.start',
        'events.emit',
        'unknown.method',
      ]) {
        await expectLater(
          native('scriptRequest', {
            ...scriptRequest(),
            'method': method,
            'params': {
              'enabledMethods': [method],
              'capabilities': {method: true},
            },
          }),
          scriptError('unavailable'),
        );
      }
      expect(calls, isEmpty);
      var requestId = 0;
      for (final method in [
        'generate.raw',
        'generate.cancel',
        'state.persist',
        'generation.start',
        'slash.trigger',
        'worldbook.get',
        'worldbook.replace',
        'storage.set',
        'storage.remove',
        'storage.clear',
        'storage.reset',
      ]) {
        expect(
          await native('scriptRequest', {
            ...scriptRequest(requestId: ++requestId),
            'method': method,
            'remainingTimeoutMs': 5000,
            'params': {'requestLeaseId': 'author-forgery'},
          }),
          method,
        );
      }
      expect(calls, [
        'generate.raw',
        'generate.cancel',
        'state.persist',
        'generation.start',
        'slash.trigger',
        'worldbook.get',
        'worldbook.replace',
        'storage.set',
        'storage.remove',
        'storage.clear',
        'storage.reset',
      ]);
    },
  );

  test(
    'native deadline rejects expired or malformed requests before dispatch',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      var calls = 0;
      final host = leasedSurface(
        (_, _, _, _, _) async => ++calls,
        enabledScriptMethods: {'generate.start'},
      );
      await readyScriptSurface(host);
      for (final timeout in [-1, 30001, 3.5, '30000', null]) {
        await expectLater(
          native('scriptRequest', {
            ...scriptRequest(),
            'method': 'generate.start',
            'remainingTimeoutMs': timeout,
          }),
          scriptError('unavailable'),
        );
      }
      await expectLater(
        native('scriptRequest', {
          ...scriptRequest(),
          'method': 'generate.start',
          'remainingTimeoutMs': 0,
        }),
        scriptError('timeout'),
      );
      expect(calls, 0);
      expect(
        await native('scriptRequest', {
          ...scriptRequest(requestId: 2),
          'method': 'generate.start',
          'remainingTimeoutMs': 30000,
        }),
        1,
      );
    },
  );

  test(
    'another document cannot reuse an admitted frame or replay a request',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      var calls = 0;
      final host = leasedSurface(
        (_, _, _, _, _) async => ++calls,
        enabledScriptMethods: {'generate.raw'},
      );
      await readyScriptSurface(host);
      final request = {...scriptRequest(), 'method': 'generate.raw'};
      expect(await native('scriptRequest', request), 1);
      await expectLater(native('scriptRequest', request), scriptError('stale'));
      await expectLater(
        native('scriptRequest', {
          ...scriptRequest(requestId: 2, documentLeaseId: 'b' * 48),
          'method': 'generate.raw',
        }),
        scriptError('stale'),
      );
      await expectLater(
        native('scriptRequest', {
          ...scriptRequest(requestId: 3, url: 'other-document'),
          'method': 'generate.raw',
        }),
        scriptError('stale'),
      );
      expect(calls, 1);
    },
  );

  test(
    'modern worldbook read routes through the exact live native lease',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      final host = leasedSurface((frame, _, method, params, lease) async {
        expect(frame.messageIndex, 3);
        expect(method, 'worldbook.get');
        expect(params, {'name': 'Selected'});
        expect(lease.isCurrent(), isTrue);
        return [
          {'uid': 42, 'content': 'Selected content'},
        ];
      });
      await readyScriptSurface(host);
      expect(
        await native('scriptRequest', {
          ...scriptRequest(),
          'method': 'worldbook.get',
          'params': {'name': 'Selected'},
        }),
        [
          {'uid': 42, 'content': 'Selected content'},
        ],
      );
      await expectLater(
        native('scriptRequest', {
          ...scriptRequest(requestId: 2),
          'method': 'worldbook.replace',
        }),
        scriptError('unavailable'),
      );
    },
  );

  test('state refresh does not reload unchanged document projection', () async {
    final calls = <MethodCall>[];
    var stateRevision = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    final host = CompatibilitySurface(
      sessionId: 'state-session',
      epoch: 1,
      projection: projection(),
      assets: CompatibilityAssets(),
      isCurrent: () => true,
      buildBridgeScript: () => 'void 0;',
      readScriptState: () => {
        'revision': stateRevision,
        'messages': <Object?>[],
      },
      onScriptRequest: (_, _, _, _, _) async => null,
    );
    addTearDown(host.dispose);
    await host.attach(23);
    await native('state', {
      'sessionId': 'state-session',
      'epoch': 1,
      'generation': 1,
      'state': 'ready',
    });
    await host.syncScriptState();
    stateRevision++;
    await host.replaceProjection(projection());
    expect(await host.syncScriptState(), isTrue);
    expect(await host.syncScriptState(), isTrue);
    expect(calls.where((call) => call.method == 'start'), hasLength(1));
    expect(calls.where((call) => call.method == 'syncProjection'), isEmpty);
    expect(
      calls.where((call) => call.method == 'syncScriptState'),
      hasLength(2),
    );
    final sync = calls.last.arguments as Map;
    expect(sync['state'], {'revision': 1, 'messages': <Object?>[]});
  });

  test(
    'projection rejection fails safely and dispose removes inbound handler',
    () async {
      final host = surface('sync-reject');
      Map? scope;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') scope = call.arguments as Map;
        return call.method != 'syncProjection';
      });
      expect(await host.attach(23), isTrue);
      await native('state', {...scope!, 'state': 'ready'});
      expect(
        await host.replaceProjection(CompatibilityProjection(messages: [])),
        isFalse,
      );
      expect(host.failure, CompatibilityIssue.failed);
      host.dispose();
      expect(await native('state', {...scope!, 'state': 'ready'}), isNull);
    },
  );
}
