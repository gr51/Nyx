// 验证兼容面的会话租约、原生命令和可撤销的脚本请求。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/core/platform/generated/web_host.g.dart' as web_host;

const _viewSuffix = '.23';
const _controlPrefix = 'dev.flutter.pigeon.nyx.NyxWebHostControlApi.';
const _eventChannelName =
    'dev.flutter.pigeon.nyx.NyxWebHostEventChannelApi.events.23';
const _controlMethods = [
  'getCapabilities',
  'start',
  'stop',
  'syncProjection',
  'syncScriptState',
  'setBackgroundScriptsActive',
  'dispatchScriptEvent',
  'rebuildFrame',
  'destroyFrame',
  'setViewportHeight',
  'measureFrame',
  'completeScriptRequest',
  'cancelScriptRequest',
];

// 原生只在通过校验的作者文档中发起脚本请求，URL 必须携带真实帧路径。
const scriptDocumentUrl =
    'https://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.invalid/frame/message-1/3';
const otherScriptDocumentUrl =
    'https://bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb.invalid/frame/message-1/3';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const document = '<html><head></head><body>offline</body></html>';

  var controlCalls = <(String, List<Object?>)>[];
  Future<Object?> Function(String method, List<Object?> arguments)?
  controlOverride;
  web_host.WebHostStartRequest? lastStart;
  var nextRequestId = 0;

  web_host.WebHostScopeMessage scopeOf(List<Object?> arguments) {
    final first = arguments.first;
    return switch (first) {
      final web_host.WebHostScopeMessage scope => scope,
      final web_host.WebHostStartRequest request => request.scope,
      final web_host.WebHostProjectionRequest request => request.scope,
      final web_host.WebHostScriptReplyMessage reply => reply.scope,
      final web_host.WebHostScriptCancellationRequest request => request.scope,
      _ => throw ArgumentError.value(first),
    };
  }

  web_host.WebHostCommandResult accepted(List<Object?> arguments) =>
      web_host.WebHostCommandResult(
        scope: scopeOf(arguments),
        outcome: web_host.WebHostCommandOutcome.accepted,
      );

  Object? acceptedReply(List<Object?> arguments) => <Object?>[
    accepted(arguments),
  ];

  Object? rejectedReply(
    List<Object?> arguments,
    web_host.WebHostFailureCode code,
  ) => <Object?>[
    web_host.WebHostCommandResult(
      scope: scopeOf(arguments),
      outcome: web_host.WebHostCommandOutcome.rejected,
      failure: web_host.WebHostFailureMessage(code: code),
    ),
  ];

  Object? measuredReply(
    List<Object?> arguments, {
    required double height,
    required double viewportHeight,
  }) => <Object?>[
    web_host.WebHostFrameMeasurementResult(
      result: accepted(arguments),
      height: height,
      viewportHeight: viewportHeight,
    ),
  ];

  void settleScript(web_host.WebHostScriptReplyMessage reply) {
    final pending = _pendingScripts.remove(reply.request.requestLeaseId);
    if (pending == null) return;
    if (reply.outcome == web_host.WebHostReplyOutcome.completed) {
      final raw = reply.resultJson;
      pending.complete(raw == null ? null : jsonDecode(raw));
      return;
    }
    pending.completeError(PlatformException(code: _failureCode(reply.failure)));
  }

  Object? defaultReply(String method, List<Object?> arguments) {
    if (method == 'getCapabilities') {
      return <Object?>[
        web_host.WebHostCapabilitiesMessage(backgroundScriptProtocol: 0),
      ];
    }
    if (method == 'completeScriptRequest') {
      final reply = arguments.first! as web_host.WebHostScriptReplyMessage;
      settleScript(reply);
      return acceptedReply([reply.scope]);
    }
    if (method == 'cancelScriptRequest') {
      final request =
          arguments.first! as web_host.WebHostScriptCancellationRequest;
      final pending = _pendingScripts.remove(request.request.requestLeaseId);
      pending?.completeError(
        PlatformException(code: _revocationCode(request.reason)),
      );
      return acceptedReply([request.scope]);
    }
    if (method == 'measureFrame') {
      return measuredReply(arguments, height: 100, viewportHeight: 600);
    }
    return acceptedReply(arguments);
  }

  void installControlMocks() {
    for (final method in _controlMethods) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_controlPrefix$method$_viewSuffix',
          web_host.NyxWebHostControlApi.pigeonChannelCodec,
        ),
        (message) async {
          final arguments = (message as List<Object?>?) ?? const <Object?>[];
          controlCalls.add((method, arguments));
          if (method == 'start') {
            lastStart = arguments.first! as web_host.WebHostStartRequest;
          }
          final reply = await controlOverride?.call(method, arguments);
          return reply ?? defaultReply(method, arguments);
        },
      );
    }
  }

  void clearControlMocks() {
    for (final method in _controlMethods) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_controlPrefix$method$_viewSuffix',
          web_host.NyxWebHostControlApi.pigeonChannelCodec,
        ),
        null,
      );
    }
  }

  // 事件通道的 listen/cancel 走方法通道；事件本体由原生按入站消息投递。
  void installEventChannel() {
    messenger.setMockMethodCallHandler(
      const MethodChannel(_eventChannelName, web_host.pigeonMethodCodec),
      (_) async => null,
    );
  }

  void mockHost([
    Future<Object?> Function(String method, List<Object?> arguments)? override,
  ]) {
    controlCalls = [];
    controlOverride = override;
    lastStart = null;
    nextRequestId = 0;
    _pendingScripts.clear();
    installEventChannel();
    installControlMocks();
  }

  void clearMocks() {
    controlCalls = [];
    controlOverride = null;
    lastStart = null;
    _pendingScripts.clear();
    messenger.setMockMethodCallHandler(
      const MethodChannel(_eventChannelName, web_host.pigeonMethodCodec),
      null,
    );
    clearControlMocks();
  }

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

  Map<String, Object?> scopeFields(web_host.WebHostScopeMessage scope) => {
    'sessionId': scope.sessionId,
    'epoch': scope.epoch,
    'generation': scope.generation,
  };

  Map<String, Object?> startScope(web_host.WebHostStartRequest request) =>
      scopeFields(request.scope);

  Future<Object?> native(String method, Map<String, Object?> message) async {
    final scope = web_host.WebHostScopeMessage(
      sessionId: message['sessionId']! as String,
      epoch: message['epoch']! as int,
      generation: message['generation']! as int,
    );
    final kind = switch (method) {
      'state' => web_host.WebHostEventKind.state,
      'diagnostics' => web_host.WebHostEventKind.diagnostics,
      'scriptRequest' => web_host.WebHostEventKind.scriptRequest,
      'scriptRequestRevoked' => web_host.WebHostEventKind.scriptRequestRevoked,
      _ => throw ArgumentError.value(method),
    };
    web_host.WebHostDocumentIdentity? documentIdentity;
    web_host.WebHostScriptRequestIdentity? requestIdentity;
    int? remainingTimeoutMs;
    web_host.WebHostRevocationReason? revocationReason;
    Completer<Object?>? pending;
    if (kind == web_host.WebHostEventKind.scriptRequest ||
        kind == web_host.WebHostEventKind.scriptRequestRevoked) {
      final url = message['documentUrl']! as String;
      documentIdentity = web_host.WebHostDocumentIdentity(
        frameId: message['id']! as String,
        documentUrl: url,
        documentLeaseId: message['documentLeaseId']! as String,
        revision: message['revision']! as int,
        origin: Uri.parse(url).origin,
        isMainFrame: false,
      );
      requestIdentity = web_host.WebHostScriptRequestIdentity(
        document: documentIdentity,
        requestId: message['requestId']! as int,
        requestLeaseId: message['requestLeaseId']! as String,
      );
      final timeout = message['remainingTimeoutMs'];
      if (timeout is int) remainingTimeoutMs = timeout;
      if (kind == web_host.WebHostEventKind.scriptRequestRevoked) {
        revocationReason = _revocationReason(message['reason'] as String?);
      }
    }
    if (kind == web_host.WebHostEventKind.scriptRequest) {
      // 原生只转发启动时协商过的脚本方法；不在列表内的调用直接拒绝。
      final allowed =
          lastStart?.enabledScriptMethods.contains(message['method']) ?? false;
      if (!allowed) {
        throw PlatformException(code: 'unavailable');
      }
      pending = Completer<Object?>();
      // 事件可能早于调用方挂上 expectLater 就完成；先标记已处理，避免假未捕获错误。
      pending.future.ignore();
      _pendingScripts[message['requestLeaseId']! as String] = pending;
    }
    await messenger.handlePlatformMessage(
      _eventChannelName,
      web_host.pigeonMethodCodec.encodeSuccessEnvelope(
        web_host.WebHostEventMessage(
          scope: scope,
          kind: kind,
          payloadJson: jsonEncode(message),
          document: documentIdentity,
          request: requestIdentity,
          remainingTimeoutMs: remainingTimeoutMs,
          revocationReason: revocationReason,
        ),
      ),
      (_) {},
    );
    if (pending != null) {
      // 先让事件进入宿主处理器，调用方随后观察到的租约与回调已就绪。
      await pumpEventQueue();
      return pending.future;
    }
    await pumpEventQueue();
    return null;
  }

  Map<String, Object?> scriptRequest({
    int? requestId,
    int revision = 1,
    String url = scriptDocumentUrl,
    String documentLeaseId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  }) {
    final id = requestId ?? ++nextRequestId;
    return {
      'sessionId': 'leased-script',
      'epoch': 1,
      'generation': 1,
      'id': 'message-1',
      'messageIndex': 3,
      'selection': 0,
      'documentUrl': url,
      'revision': revision,
      'requestId': id,
      'requestLeaseId': id.toRadixString(16).padLeft(48, '0'),
      'documentLeaseId': documentLeaseId,
      'method': 'vars.set',
      'params': <String, Object?>{},
      'remainingTimeoutMs': 29000,
    };
  }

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

  tearDown(clearMocks);

  test(
    'claims one surface per session and releases the lease on dispose',
    () async {
      mockHost();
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
    final starts = <web_host.WebHostStartRequest>[];
    mockHost((method, arguments) async {
      if (method == 'start') {
        starts.add(arguments.first! as web_host.WebHostStartRequest);
      }
      return null;
    });
    final host = surface('mirror-session');
    expect(await host.attach(23), isTrue);
    await native('state', {
      'sessionId': 'mirror-session',
      'epoch': 1,
      'generation': 1,
      'state': 'ready',
    });
    final start = starts.single;
    expect(start.scope.sessionId, 'mirror-session');
    expect(start.frames, [
      web_host.WebHostFrameMessage(
        id: 'message-1',
        document: document,
        selection: 0,
        variablesJson: '{}',
      ),
    ]);
    expect(await host.destroyFrame('unknown'), isFalse);
    final mirror = await host.readFakeMirror('message-1');
    expect(mirror, isNull);
    expect(
      controlCalls.map((call) => call.$1),
      isNot(contains('destroyFrame')),
    );
    expect(controlCalls.last.$1, 'start');
    host.dispose();
  });

  test('stale generations invalidate delayed host results', () async {
    final pending = Completer<Object?>();
    late List<Object?> measurementArguments;
    mockHost((method, arguments) async {
      if (method == 'measureFrame') {
        measurementArguments = arguments;
        return pending.future;
      }
      return null;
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
    pending.complete(
      measuredReply(measurementArguments, height: 300, viewportHeight: 700),
    );
    expect(await measurement, isNull);
    host.dispose();
  });

  test(
    'unavailable channels and invalid native replies stay classified',
    () async {
      clearMocks();
      // 事件通道仍可订阅，但控制命令没有宿主实现。
      installEventChannel();
      final unavailable = surface('unavailable-session');
      expect(await unavailable.attach(23), isFalse);
      expect(unavailable.failure, CompatibilityIssue.unavailable);
      unavailable.dispose();

      mockHost(
        (method, arguments) async => method == 'start' ? <Object?>[null] : null,
      );
      final invalid = surface('invalid-session');
      expect(await invalid.attach(23), isFalse);
      expect(invalid.failure, CompatibilityIssue.failed);
      invalid.dispose();
    },
  );

  for (final (code, issue) in [
    (web_host.WebHostFailureCode.busy, CompatibilityIssue.busy),
    (web_host.WebHostFailureCode.unavailable, CompatibilityIssue.unavailable),
    (
      web_host.WebHostFailureCode.inputTooLarge,
      CompatibilityIssue.inputTooLarge,
    ),
    (web_host.WebHostFailureCode.invalidInput, CompatibilityIssue.invalidInput),
    (web_host.WebHostFailureCode.rendererGone, CompatibilityIssue.rendererGone),
    (web_host.WebHostFailureCode.failed, CompatibilityIssue.failed),
  ]) {
    test(
      'start error ${code.name} stays classified and can recover after detach',
      () async {
        final host = surface('recover-${code.name}');
        addTearDown(host.dispose);
        mockHost(
          (method, arguments) async =>
              method == 'start' ? rejectedReply(arguments, code) : null,
        );
        expect(await host.attach(23), isFalse);
        expect(host.failure, issue);
        host.detach();
        mockHost();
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
      final starts = <web_host.WebHostStartRequest>[];
      late List<Object?> syncArguments;
      mockHost((method, arguments) async {
        if (method == 'start') {
          starts.add(arguments.first! as web_host.WebHostStartRequest);
        }
        if (method == 'syncProjection') {
          syncArguments = arguments;
          entered.complete();
          return oldSync.future;
        }
        return null;
      });
      expect(await host.attach(23), isTrue);
      await native('state', {...startScope(starts.last), 'state': 'ready'});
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
      await native('state', {...startScope(starts.last), 'state': 'ready'});
      oldSync.complete(
        rejectedReply(syncArguments, web_host.WebHostFailureCode.rendererGone),
      );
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
      late List<Object?> firstArguments;
      var starts = 0;
      mockHost((method, arguments) async {
        if (method == 'start' && starts++ == 0) {
          firstArguments = arguments;
          entered.complete();
          return oldStart.future;
        }
        return null;
      });
      final first = host.attach(23);
      await entered.future;
      host.detach();
      expect(await host.attach(23), isTrue);
      oldStart.complete(
        rejectedReply(firstArguments, web_host.WebHostFailureCode.failed),
      );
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
      late web_host.WebHostStartRequest startRequest;
      mockHost((method, arguments) async {
        if (method == 'start') {
          startRequest = arguments.first! as web_host.WebHostStartRequest;
        }
        return null;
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
          expect(documentId, scriptDocumentUrl);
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
      expect(startRequest.bridgeScript, 'void 0;');
      expect(startRequest.enabledScriptMethods, contains('vars.set'));
      final request = {
        ...scriptRequest(),
        'sessionId': 'script-session',
        'params': {'expectedRevision': 2},
      };
      await expectLater(
        native('scriptRequest', {
          ...scriptRequest(requestId: 99),
          'sessionId': 'script-session',
          'messageIndex': 2,
        }),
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
    mockHost();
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
      ('documentUrl', otherScriptDocumentUrl),
      ('requestId', 2),
      ('requestLeaseId', '1'.padLeft(48, '1')),
      ('documentLeaseId', 'b'.padLeft(48, 'b')),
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
    late List<Object?> rebuildArguments;
    mockHost((method, arguments) async {
      if (method == 'rebuildFrame') {
        rebuildArguments = arguments;
        return rebuildAck.future;
      }
      return null;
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
    await pumpEventQueue();
    expect(leases.single.isCurrent(), isTrue);
    final rebuild = host.rebuildFrame('message-1');
    expect(leases.single.isCurrent(), isFalse);
    await revoked; // 原生命令和旧宿主任务尚未结束。
    final next = scriptRequest(
      requestId: 4,
      url: otherScriptDocumentUrl,
      documentLeaseId: 'b'.padLeft(48, 'b'),
    );
    await expectLater(
      native(
        'scriptRequest',
        scriptRequest(
          requestId: 2,
          url: otherScriptDocumentUrl,
          documentLeaseId: 'b'.padLeft(48, 'b'),
        ),
      ),
      scriptError('stale'),
    );
    rebuildAck.complete(acceptedReply(rebuildArguments));
    expect(await rebuild, isTrue);
    await expectLater(
      native('scriptRequest', {...old, 'requestId': 3}),
      scriptError('stale'),
    );
    final result = native('scriptRequest', next);
    await pumpEventQueue();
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
    'diagnostics preserve interactive scroll without a height change',
    () async {
      mockHost();
      final host = leasedSurface((_, _, _, _, _) async => null);
      await readyScriptSurface(host);
      Future<void> report(Object? interactive) async {
        await native('diagnostics', {
          ...startScope(lastStart!),
          'revision': 1,
          'frames': jsonEncode([
            {
              'id': 'message-1',
              'height': 600,
              'issues': <String>[],
              'interactiveScroll': interactive,
            },
          ]),
        });
      }

      await report(true);
      expect(host.documents.single.height, 600);
      expect(host.documents.single.interactiveScroll, isTrue);
      await report(false);
      expect(host.documents.single.height, 600);
      expect(host.documents.single.interactiveScroll, isFalse);
      await report('true');
      expect(host.documents.single.interactiveScroll, isFalse);
      expect(controlCalls.where((call) => call.$1 == 'rebuildFrame'), isEmpty);
    },
  );

  test(
    'author reload retires one mount and rejects the old document',
    () async {
      mockHost();
      final oldReply = Completer<Object?>();
      CompatibilityScriptLease? oldLease;
      final host = leasedSurface((_, _, _, _, lease) async {
        oldLease ??= lease;
        // 显式等待可空结果，避免混合 String 时推断 Future<Object> 后把 Future<Object?> 当作值返回。
        return lease == oldLease ? await oldReply.future : 'new document';
      });
      await readyScriptSurface(host);
      final old = scriptRequest();
      final revoked = expectLater(
        native('scriptRequest', old),
        scriptError('stale'),
      );
      await pumpEventQueue();
      expect(oldLease!.isCurrent(), isTrue);
      Future<void> report(String url, int mount, {int revision = 1}) async {
        await native('diagnostics', {
          ...startScope(lastStart!),
          'revision': revision,
          'frames': jsonEncode([
            {
              'id': 'message-1',
              'issues': <String>[],
              'reloadUrl': url,
              'reloadMount': mount,
            },
          ]),
        });
      }

      int rebuilds() =>
          controlCalls.where((call) => call.$1 == 'rebuildFrame').length;

      await report(scriptDocumentUrl, 11, revision: 2);
      await report('$scriptDocumentUrl?unexpected=1', 11);
      await report(
        scriptDocumentUrl.replaceFirst('/message-1/', '/other-frame/'),
        11,
      );
      await report(otherScriptDocumentUrl, 11);
      expect(rebuilds(), 0);
      expect(oldLease!.isCurrent(), isTrue);
      await report(scriptDocumentUrl, 11);
      await revoked;
      expect(oldLease!.isCurrent(), isFalse);
      expect(await oldLease!.ended, CompatibilityScriptRevocation.stale);
      expect(rebuilds(), 1);
      await report(scriptDocumentUrl, 11);
      await report(scriptDocumentUrl, 10);
      await report(scriptDocumentUrl, 12);
      expect(rebuilds(), 1);
      await expectLater(
        native('scriptRequest', {
          ...old,
          'requestId': 2,
          'requestLeaseId': '2'.padLeft(48, '0'),
        }),
        scriptError('stale'),
      );
      expect(
        await native(
          'scriptRequest',
          scriptRequest(
            requestId: 3,
            url: otherScriptDocumentUrl,
            documentLeaseId: 'b' * 48,
          ),
        ),
        'new document',
      );
      oldReply.complete('ignored');
      await report(otherScriptDocumentUrl, 12);
      expect(rebuilds(), 2);
    },
  );

  test(
    'projection update revokes leases and ignores an older frame ACK',
    () async {
      final oldAck = Completer<Object?>();
      final newAck = Completer<Object?>();
      var rebuilds = 0;
      late List<Object?> oldArguments;
      late List<Object?> newArguments;
      mockHost((method, arguments) async {
        if (method == 'rebuildFrame') {
          if (rebuilds++ == 0) {
            oldArguments = arguments;
            return oldAck.future;
          }
          newArguments = arguments;
          return newAck.future;
        }
        return null;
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
      await pumpEventQueue();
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
      oldAck.complete(acceptedReply(oldArguments));
      expect(await oldRebuild, isFalse);
      await expectLater(
        native('scriptRequest', scriptRequest(requestId: 2, revision: 3)),
        scriptError('stale'),
      );
      newAck.complete(acceptedReply(newArguments));
      expect(await newRebuild, isTrue);
    },
  );

  test('destroy closes admission until a document is rebuilt', () async {
    mockHost();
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
    await pumpEventQueue();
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
      mockHost();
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
      await pumpEventQueue();
      if (terminate) {
        host.dispose();
      } else {
        await native('state', {
          ...request,
          'state': 'failed',
          'reason': 'unavailable',
        });
      }
      expect(await lease.ended, reason);
      await pending;
      reply.complete(null);
    });
  }

  test(
    'generation, slash and cancellation are unavailable by default',
    () async {
      mockHost();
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
    mockHost();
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
      mockHost();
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
        expect(lease.identity.documentUrl, scriptDocumentUrl);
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
        'chat.messages.get': 'chat.messages.get',
        'chat.draft.get': 'chat.draft.get',
        'chat.draft.set': 'chat.draft.set',
        'chat.messages.set': 'chat.messages.set',
        'chat.messages.create': 'chat.messages.create',
        'chat.messages.delete': 'chat.messages.delete',
        'chat.messages.rotate': 'chat.messages.rotate',
        'vars.get': 'vars.get',
        'vars.replace': 'vars.replace',
        'resource.worldbook.get': 'resource.worldbook.get',
        'resource.worldbook.document': 'resource.worldbook.document',
        'resource.worldbook.replace': 'resource.worldbook.replace',
        'resource.worldbook.entries': 'resource.worldbook.entries',
        'resource.worldbook.settings': 'resource.worldbook.settings',
        'resource.worldbook.settings.set': 'resource.worldbook.settings.set',
        'resource.worldbook.character': 'resource.worldbook.character',
        'resource.worldbook.names': 'resource.worldbook.names',
        'resource.worldbook.characterNames':
            'resource.worldbook.characterNames',
        'resource.worldbook.chatName': 'resource.worldbook.chatName',
        'resource.worldbook.globalNames': 'resource.worldbook.globalNames',
        'character.get': 'character.get',
        'persona.get': 'persona.get',
        'preset.get': 'preset.get',
        'session.resources': 'session.resources',
        'resource.document': 'resource.document',
        'commands.execute': 'commands.execute',
        'generation.start': 'generation.start',
        'generation.raw': 'generation.raw',
        'generation.cancel': 'generation.cancel',
        'storage.entries.set': 'storage.entries.set',
        'storage.entries.remove': 'storage.entries.remove',
        'storage.entries.clear': 'storage.entries.clear',
        'storage.entries.reset': 'storage.entries.reset',
        'event.subscribe': 'event.subscribe',
        'event.unsubscribe': 'event.unsubscribe',
        'event.emit': 'event.emit',
        'event.emitAndWait': 'event.emitAndWait',
        'event.ack': 'event.ack',
        'prompt.inject': 'prompt.inject',
        'script.buttons.set': 'script.buttons.set',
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
      mockHost();
      var calls = 0;
      final host = leasedSurface(
        (_, _, _, _, _) async => ++calls,
        enabledScriptMethods: {'generate.start'},
      );
      await readyScriptSurface(host);
      for (final timeout in [-1, 30001]) {
        await expectLater(
          native('scriptRequest', {
            ...scriptRequest(),
            'method': 'generate.start',
            'remainingTimeoutMs': timeout,
          }),
          scriptError('timeout'),
        );
      }
      for (final timeout in <Object?>[3.5, '30000', null]) {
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
          ...scriptRequest(requestId: 100),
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
      mockHost();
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
          ...scriptRequest(requestId: 3, url: otherScriptDocumentUrl),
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
      mockHost();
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

  test(
    'ready serializes projection and script state before background activation',
    () async {
      final projectionAccepted = Completer<Object?>();
      final scriptStateAccepted = Completer<Object?>();
      final commands = <String>[];
      mockHost((method, arguments) async {
        commands.add(method);
        if (method == 'getCapabilities') {
          return <Object?>[
            web_host.WebHostCapabilitiesMessage(backgroundScriptProtocol: 1),
          ];
        }
        if (method == 'syncProjection') return projectionAccepted.future;
        if (method == 'syncScriptState') return scriptStateAccepted.future;
        return null;
      });
      final host = CompatibilitySurface(
        sessionId: 'ready-sync-order',
        epoch: 1,
        projection: scriptProjection(),
        assets: CompatibilityAssets(),
        isCurrent: () => true,
        buildBridgeScript: () => 'void 0;',
        readScriptState: () => {'revision': 1, 'messages': <Object?>[]},
        onScriptRequest: (_, _, _, _, _) async => null,
        backgroundScriptSet: CompatibilityBackgroundScriptSet(const []),
      );
      addTearDown(host.dispose);
      addTearDown(() {
        if (!projectionAccepted.isCompleted) projectionAccepted.complete();
        if (!scriptStateAccepted.isCompleted) scriptStateAccepted.complete();
      });
      expect(await host.attach(23), isTrue);
      await host.replaceProjection(
        scriptProjection('<html><body>最新正文</body></html>'),
      );
      await native('state', {
        'sessionId': host.sessionId,
        'epoch': host.epoch,
        'generation': 1,
        'state': 'ready',
      });
      expect(
        commands.where((method) => method == 'syncProjection'),
        hasLength(1),
      );
      expect(commands, isNot(contains('syncScriptState')));
      expect(commands, isNot(contains('setBackgroundScriptsActive')));

      projectionAccepted.complete(
        acceptedReply(
          controlCalls.firstWhere((call) => call.$1 == 'syncProjection').$2,
        ),
      );
      await pumpEventQueue();
      expect(
        commands.where((method) => method == 'syncScriptState'),
        hasLength(1),
      );
      expect(commands, isNot(contains('setBackgroundScriptsActive')));

      scriptStateAccepted.complete(
        acceptedReply(
          controlCalls.firstWhere((call) => call.$1 == 'syncScriptState').$2,
        ),
      );
      await pumpEventQueue();
      expect(
        commands.where((method) => method == 'setBackgroundScriptsActive'),
        hasLength(1),
      );
      expect(host.state.value, CompatibilitySurfaceState.ready);
    },
  );

  test(
    'background deactivation does not wait for an activation acknowledgement',
    () async {
      final activationAccepted = Completer<Object?>();
      var holdActivation = false;
      mockHost((method, arguments) async {
        if (method == 'getCapabilities') {
          return <Object?>[
            web_host.WebHostCapabilitiesMessage(backgroundScriptProtocol: 1),
          ];
        }
        if (method == 'setBackgroundScriptsActive' &&
            holdActivation &&
            arguments[1] == true) {
          return activationAccepted.future;
        }
        return null;
      });
      final host = CompatibilitySurface(
        sessionId: 'background-stop-order',
        epoch: 1,
        projection: scriptProjection(),
        assets: CompatibilityAssets(),
        isCurrent: () => true,
        buildBridgeScript: () => 'void 0;',
        readScriptState: () => {'revision': 1, 'messages': <Object?>[]},
        onScriptRequest: (_, _, _, _, _) async => null,
        backgroundScriptSet: CompatibilityBackgroundScriptSet(const []),
      );
      addTearDown(host.dispose);
      addTearDown(() {
        if (!activationAccepted.isCompleted) activationAccepted.complete();
      });
      await readyScriptSurface(host);
      holdActivation = true;
      final activation = host.setBackgroundScriptsActive(true);
      await pumpEventQueue();
      final start = controlCalls.lastWhere(
        (call) => call.$1 == 'setBackgroundScriptsActive',
      );
      expect(start.$2[1], isTrue);
      expect(await host.setBackgroundScriptsActive(false), isTrue);
      expect(controlCalls.last.$1, 'setBackgroundScriptsActive');
      expect(controlCalls.last.$2[1], isFalse);
      activationAccepted.complete(acceptedReply(start.$2));
      expect(await activation, isTrue);
      expect(host.state.value, CompatibilitySurfaceState.ready);
    },
  );

  test(
    'detach discards queued syncs without blocking the next generation',
    () async {
      final oldProjectionAccepted = Completer<Object?>();
      late List<Object?> oldArguments;
      mockHost((method, arguments) async {
        if (method == 'syncProjection') {
          oldArguments = arguments;
          return oldProjectionAccepted.future;
        }
        return null;
      });
      final host = CompatibilitySurface(
        sessionId: 'queued-stale-generation',
        epoch: 1,
        projection: scriptProjection(),
        assets: CompatibilityAssets(),
        isCurrent: () => true,
        buildBridgeScript: () => 'void 0;',
        readScriptState: () => {'revision': 1, 'messages': <Object?>[]},
        onScriptRequest: (_, _, _, _, _) async => null,
      );
      addTearDown(host.dispose);
      addTearDown(() {
        if (!oldProjectionAccepted.isCompleted) {
          oldProjectionAccepted.complete();
        }
      });
      await readyScriptSurface(host);
      final projection = host.replaceProjection(
        scriptProjection('<html><body>新文档</body></html>'),
      );
      await pumpEventQueue();
      final state = host.syncScriptState();
      host.detach();
      expect(await host.attach(23), isTrue);
      await native('state', {...startScope(lastStart!), 'state': 'ready'});
      expect(host.state.value, CompatibilitySurfaceState.ready);
      expect(await host.syncScriptState(), isTrue);
      oldProjectionAccepted.complete(acceptedReply(oldArguments));
      expect(await projection, isFalse);
      expect(await state, isFalse);
      final states = controlCalls.where((call) => call.$1 == 'syncScriptState');
      expect(states.map((call) => scopeOf(call.$2).generation), [1, 3]);
      expect(host.failure, isNull);
      expect(host.state.value, CompatibilitySurfaceState.ready);
    },
  );

  test('projection waits for an in-flight script state sync without dropping updates', () async {
    final stateAccepted = Completer<Object?>();
    var holdState = false;
    mockHost((method, arguments) async {
      if (method == 'syncScriptState' && holdState) return stateAccepted.future;
      return null;
    });
    var revision = 1;
    final host = CompatibilitySurface(
      sessionId: 'state-before-projection',
      epoch: 1,
      projection: scriptProjection(),
      assets: CompatibilityAssets(),
      isCurrent: () => true,
      buildBridgeScript: () => 'void 0;',
      readScriptState: () => {'revision': revision, 'messages': <Object?>[]},
      onScriptRequest: (_, _, _, _, _) async => null,
    );
    addTearDown(host.dispose);
    addTearDown(() {
      if (!stateAccepted.isCompleted) stateAccepted.complete();
    });
    await readyScriptSurface(host);
    holdState = true;
    revision++;
    final stateSync = host.syncScriptState();
    await pumpEventQueue();
    final projectionSync = host.replaceProjection(
      scriptProjection('<html><body>变量同步后的正文</body></html>'),
    );
    await pumpEventQueue();
    expect(controlCalls.where((call) => call.$1 == 'syncProjection'), isEmpty);
    stateAccepted.complete(
      acceptedReply(
        controlCalls.lastWhere((call) => call.$1 == 'syncScriptState').$2,
      ),
    );
    expect(await stateSync, isTrue);
    expect(await projectionSync, isTrue);
    expect(
      controlCalls.where((call) => call.$1 == 'syncProjection'),
      hasLength(1),
    );
    expect(host.state.value, CompatibilitySurfaceState.ready);
  });

  test(
    'ready listener viewport work finishes before a projection starts',
    () async {
      final viewportAccepted = Completer<Object?>();
      mockHost((method, arguments) async {
        if (method == 'setViewportHeight') return viewportAccepted.future;
        return null;
      });
      final host = surface('ready-listener-sync-order');
      addTearDown(host.dispose);
      addTearDown(() {
        if (!viewportAccepted.isCompleted) viewportAccepted.complete();
      });
      Future<bool>? viewport;
      host.state.addListener(() {
        if (host.state.value == CompatibilitySurfaceState.ready) {
          viewport = host.setViewportHeight(600);
        }
      });
      expect(await host.attach(23), isTrue);
      await host.replaceProjection(
        scriptProjection('<html><body>加载期间的新正文</body></html>'),
      );
      await native('state', {...startScope(lastStart!), 'state': 'ready'});
      expect(
        controlCalls.where((call) => call.$1 == 'syncProjection'),
        isEmpty,
      );
      expect(host.failure, isNull);
      viewportAccepted.complete(
        acceptedReply(
          controlCalls.lastWhere((call) => call.$1 == 'setViewportHeight').$2,
        ),
      );
      await viewport;
      await pumpEventQueue();
      expect(
        controlCalls.where((call) => call.$1 == 'syncProjection'),
        hasLength(1),
      );
      expect(host.state.value, CompatibilitySurfaceState.ready);
      expect(host.failure, isNull);
    },
  );

  test(
    'viewport commands cannot overtake a sync queued during their wait',
    () async {
      final stateAccepted = Completer<Object?>();
      final projectionAccepted = Completer<Object?>();
      var holdState = false;
      var projectionInFlight = false;
      mockHost((method, arguments) async {
        if (method == 'syncScriptState' && holdState) {
          return stateAccepted.future;
        }
        if (method == 'syncProjection') {
          projectionInFlight = true;
          final reply = await projectionAccepted.future;
          projectionInFlight = false;
          return reply;
        }
        if (method == 'setViewportHeight' && projectionInFlight) {
          return rejectedReply(arguments, web_host.WebHostFailureCode.busy);
        }
        return null;
      });
      var revision = 1;
      final host = CompatibilitySurface(
        sessionId: 'viewport-sync-order',
        epoch: 1,
        projection: scriptProjection(),
        assets: CompatibilityAssets(),
        isCurrent: () => true,
        buildBridgeScript: () => 'void 0;',
        readScriptState: () => {'revision': revision, 'messages': <Object?>[]},
        onScriptRequest: (_, _, _, _, _) async => null,
      );
      addTearDown(host.dispose);
      addTearDown(() {
        if (!stateAccepted.isCompleted) stateAccepted.complete();
        if (!projectionAccepted.isCompleted) projectionAccepted.complete();
      });
      await readyScriptSurface(host);
      holdState = true;
      revision++;
      final state = host.syncScriptState();
      await pumpEventQueue();
      final viewport = host.setViewportHeight(600);
      final projection = host.replaceProjection(
        scriptProjection('<html><body>更新布局</body></html>'),
      );
      stateAccepted.complete(
        acceptedReply(
          controlCalls.lastWhere((call) => call.$1 == 'syncScriptState').$2,
        ),
      );
      await pumpEventQueue();
      expect(await state, isTrue);
      expect(host.failure, isNull);
      expect(
        controlCalls.where((call) => call.$1 == 'setViewportHeight'),
        hasLength(1),
      );
      expect(await viewport, isTrue);
      projectionAccepted.complete(
        acceptedReply(
          controlCalls.lastWhere((call) => call.$1 == 'syncProjection').$2,
        ),
      );
      expect(await projection, isTrue);
      expect(host.state.value, CompatibilitySurfaceState.ready);
      expect(await host.setViewportHeight(700), isTrue);
    },
  );

  test('state refresh does not reload unchanged document projection', () async {
    final calls = <(String, List<Object?>)>[];
    var stateRevision = 0;
    mockHost((method, arguments) async {
      calls.add((method, arguments));
      return null;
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
    expect(calls.where((call) => call.$1 == 'start'), hasLength(1));
    expect(calls.where((call) => call.$1 == 'syncProjection'), isEmpty);
    expect(calls.where((call) => call.$1 == 'syncScriptState'), hasLength(2));
    final sync = calls.last;
    expect(sync.$1, 'syncScriptState');
    expect(jsonDecode(sync.$2[1]! as String), {
      'revision': 1,
      'messages': <Object?>[],
    });
  });

  test(
    'projection rejection fails safely and dispose removes inbound handler',
    () async {
      final host = surface('sync-reject');
      late web_host.WebHostStartRequest startRequest;
      mockHost((method, arguments) async {
        if (method == 'start') {
          startRequest = arguments.first! as web_host.WebHostStartRequest;
        }
        if (method == 'syncProjection') {
          return rejectedReply(arguments, web_host.WebHostFailureCode.failed);
        }
        return null;
      });
      expect(await host.attach(23), isTrue);
      await native('state', {...startScope(startRequest), 'state': 'ready'});
      expect(
        await host.replaceProjection(CompatibilityProjection(messages: [])),
        isFalse,
      );
      expect(host.failure, CompatibilityIssue.failed);
      host.dispose();
      await pumpEventQueue();
      expect(
        await native('state', {...startScope(startRequest), 'state': 'ready'}),
        isNull,
      );
    },
  );
}

final _pendingScripts = <String, Completer<Object?>>{};

String _failureCode(web_host.WebHostFailureMessage? failure) =>
    switch (failure?.code) {
      web_host.WebHostFailureCode.unavailable => 'unavailable',
      web_host.WebHostFailureCode.busy => 'busy',
      web_host.WebHostFailureCode.stale => 'stale',
      web_host.WebHostFailureCode.invalidInput => 'invalid_input',
      web_host.WebHostFailureCode.inputTooLarge => 'input_too_large',
      web_host.WebHostFailureCode.forbidden => 'forbidden',
      web_host.WebHostFailureCode.limit => 'resource_limit',
      web_host.WebHostFailureCode.timeout => 'timeout',
      web_host.WebHostFailureCode.closed => 'closed',
      web_host.WebHostFailureCode.rendererGone => 'renderer_gone',
      web_host.WebHostFailureCode.notFound => 'not_found',
      web_host.WebHostFailureCode.conflict => 'conflict',
      web_host.WebHostFailureCode.saveFailed => 'save_failed',
      web_host.WebHostFailureCode.denied => 'denied',
      web_host.WebHostFailureCode.failed => 'failed',
      null => 'failed',
    };

String _revocationCode(web_host.WebHostRevocationReason reason) =>
    switch (reason) {
      web_host.WebHostRevocationReason.cancelled => 'cancelled',
      web_host.WebHostRevocationReason.timeout => 'timeout',
      web_host.WebHostRevocationReason.stale => 'stale',
      web_host.WebHostRevocationReason.unavailable => 'unavailable',
      web_host.WebHostRevocationReason.closed => 'closed',
    };

web_host.WebHostRevocationReason _revocationReason(String? value) =>
    switch (value) {
      'cancelled' => web_host.WebHostRevocationReason.cancelled,
      'timeout' => web_host.WebHostRevocationReason.timeout,
      'stale' => web_host.WebHostRevocationReason.stale,
      'unavailable' => web_host.WebHostRevocationReason.unavailable,
      'closed' => web_host.WebHostRevocationReason.closed,
      _ => web_host.WebHostRevocationReason.stale,
    };
