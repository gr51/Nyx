// 验证插件平台协议的能力隔离、真实事件载荷与跨代存储提交守卫。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/core/platform/local_plugin_execution_manager.dart';
import 'package:nyx/core/platform/generated/web_host.g.dart' as web_host;

const _hostPrefix = 'dev.flutter.pigeon.nyx.NyxPluginHostApi.';
const _callbackPrefix = 'dev.flutter.pigeon.nyx.NyxPluginHostCallbackApi.';
const _documentLeaseId = '11111111-1111-1111-1111-111111111111';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final scope = {
    'sessionId': 's',
    'instanceId': 'i',
    'sessionEpoch': 3,
    'run': 1,
  };
  var hostCalls = <(String, List<Object?>)>[];
  Future<Object?> Function(String method, List<Object?> arguments)?
  hostOverride;

  var viewSuffix = '';
  final runtimeCreations = <String>[];
  final runtimeDisposals = <String>[];
  Completer<void>? allocationGate;
  final suffixes = <String>{};
  void installHost(String suffix) {
    suffixes.add(suffix);
    for (final method in ['start', 'event', 'generationDelta', 'stop']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_hostPrefix$method$suffix',
          web_host.NyxPluginHostApi.pigeonChannelCodec,
        ),
        (message) async {
          final arguments = (message as List<Object?>?) ?? const <Object?>[];
          hostCalls.add((method, arguments));
          final reply = await hostOverride?.call(method, arguments);
          return reply ?? <Object?>[];
        },
      );
    }
  }

  void mockHost([
    Future<Object?> Function(String method, List<Object?> arguments)? override,
  ]) {
    hostCalls = [];
    hostOverride = override;
    if (viewSuffix.isNotEmpty) installHost(viewSuffix);
  }

  setUp(() {
    viewSuffix = '';
    runtimeCreations.clear();
    runtimeDisposals.clear();
    allocationGate = null;
    for (final method in ['create', 'dispose']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          'dev.flutter.pigeon.nyx.NyxPluginRuntimeManagerApi.$method',
          web_host.NyxPluginRuntimeManagerApi.pigeonChannelCodec,
        ),
        (message) async {
          final runtimeId = (message as List<Object?>).single! as String;
          if (method == 'create') {
            runtimeCreations.add(runtimeId);
            viewSuffix = '.$runtimeId';
            installHost(viewSuffix);
            await allocationGate?.future;
          } else {
            runtimeDisposals.add(runtimeId);
          }
          return <Object?>[];
        },
      );
    }
  });

  void clearMocks() {
    hostCalls = [];
    hostOverride = null;
    for (final suffix in suffixes) {
      for (final method in ['start', 'event', 'generationDelta', 'stop']) {
        messenger.setMockDecodedMessageHandler<Object?>(
          BasicMessageChannel<Object?>(
            '$_hostPrefix$method$suffix',
            web_host.NyxPluginHostApi.pigeonChannelCodec,
          ),
          null,
        );
      }
    }
    suffixes.clear();
  }

  Future<Object?> rawNative(String method, Object? message) async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      '$_callbackPrefix$method$viewSuffix',
      web_host.NyxPluginHostCallbackApi.pigeonChannelCodec.encodeMessage(
        <Object?>[message],
      ),
      response.complete,
    );
    final bytes = await response.future;
    if (bytes == null) return null;
    final reply =
        web_host.NyxPluginHostCallbackApi.pigeonChannelCodec.decodeMessage(
              bytes,
            )!
            as List<Object?>;
    if (reply.length > 1) {
      throw PlatformException(
        code: reply[0]! as String,
        message: reply[1] as String?,
        details: reply[2],
      );
    }
    return reply.isEmpty ? null : reply.first;
  }

  Future<Object?> native(String method, Map<String, Object?> msg) async {
    final message = <String, Object?>{...scope, ...msg};
    if (method == 'state' &&
        message['state'] == 'ready' &&
        !message.containsKey('documentLeaseId')) {
      message['documentLeaseId'] = _documentLeaseId;
    }
    return rawNative(method, jsonEncode(message));
  }

  PluginRuntimeConfiguration configuration(Set<String> capabilities) =>
      PluginRuntimeConfiguration(
        sessionId: 's',
        instanceId: 'i',
        epoch: 3,
        entry: 'index.js',
        files: {'index.js': Uint8List(0)},
        capabilities: capabilities,
        contextSnapshot: const {'draft': 'private'},
        initialState: const {'count': '1'},
      );
  tearDown(clearMocks);

  test(
    'session manager runs SDK without UI and revokes pending callbacks',
    () async {
      mockHost();
      final manager = LocalPluginExecutionManager();
      addTearDown(manager.dispose);
      final entered = Completer<PluginSdkRequest>();
      final release = Completer<Object?>();
      final runtime = LocalPluginRuntime(
        configuration: configuration({'sdk.invoke'}),
        isCurrent: () => true,
        onStorage: (_) async => null,
        onSdk: (request) {
          entered.complete(request);
          return release.future;
        },
      );
      await manager.retain(runtime);
      await manager.retain(runtime);
      expect(runtimeCreations, hasLength(1));
      expect(hostCalls.where((call) => call.$1 == 'start'), hasLength(1));
      expect(runtime.surfaceCreationParams, isNull);
      await native('state', {
        'state': 'ready',
        'capability': 'runtime.lifecycle',
      });
      expect(runtime.state.value, PluginRuntimeState.ready);
      final pending = native('sdk', {
        'capability': 'sdk.invoke',
        'documentLeaseId': _documentLeaseId,
        'operation': 'resources.list',
        'arguments': const <String, Object?>{},
      });
      final request = await entered.future;
      expect(request.isDocumentCurrent(), isTrue);
      final rejected = expectLater(
        pending,
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'stale_or_denied',
          ),
        ),
      );
      manager.clear();
      expect(request.isDocumentCurrent(), isFalse);
      release.complete(const <Object?>[]);
      await rejected;
      await Future<void>.delayed(Duration.zero);
      expect(runtimeDisposals, runtimeCreations);
      expect(runtime.state.value, PluginRuntimeState.disposed);
    },
  );

  test('native Activity detach invalidates an outstanding SDK lease', () async {
    mockHost();
    final entered = Completer<PluginSdkRequest>();
    final release = Completer<Object?>();
    var revocations = 0;
    final runtime = LocalPluginRuntime(
      configuration: configuration({'sdk.invoke'}),
      isCurrent: () => true,
      onStorage: (_) async => null,
      onDocumentRevoked: () => revocations++,
      onSdk: (request) {
        entered.complete(request);
        return release.future;
      },
    );
    addTearDown(runtime.dispose);
    await runtime.start();
    await native('state', {
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    final pending = native('sdk', {
      'capability': 'sdk.invoke',
      'documentLeaseId': _documentLeaseId,
      'operation': 'storage.set',
      'arguments': {'key': 'late', 'value': 'rejected'},
    });
    final request = await entered.future;
    final rejected = expectLater(
      pending,
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'stale_or_denied',
        ),
      ),
    );
    final beforeDetach = revocations;
    await native('state', {
      'state': 'load_failed',
      'capability': 'runtime.lifecycle',
      'documentLeaseId': _documentLeaseId,
    });
    expect(request.isDocumentCurrent(), isFalse);
    expect(revocations, beforeDetach + 1);
    expect(runtime.state.value, PluginRuntimeState.failed);
    release.complete(null);
    await rejected;
    runtime.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(runtimeDisposals, runtimeCreations);
  });

  test(
    'late platform allocation is released after session manager closes',
    () async {
      mockHost();
      allocationGate = Completer<void>();
      final manager = LocalPluginExecutionManager();
      final runtime = LocalPluginRuntime(
        configuration: configuration({}),
        isCurrent: () => true,
        onStorage: (_) async => null,
      );
      final starting = manager.retain(runtime);
      await Future<void>.delayed(Duration.zero);
      expect(runtimeCreations, hasLength(1));
      manager.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(runtimeDisposals, runtimeCreations);
      allocationGate!.complete();
      await starting;
      await Future<void>.delayed(Duration.zero);
      expect(runtimeDisposals, runtimeCreations);
      expect(hostCalls.where((call) => call.$1 == 'start'), isEmpty);
      expect(runtime.state.value, PluginRuntimeState.disposed);
    },
  );

  test(
    'manifest CSS stays ordered, package-local and author-independent',
    () async {
      PluginRuntimeConfiguration styles(List<String> css) =>
          PluginRuntimeConfiguration(
            sessionId: 's',
            instanceId: 'i',
            epoch: 3,
            entry: 'index.js',
            css: css,
            files: {
              for (final name in ['index.js', 'theme/base.css', 'panel.css'])
                name: Uint8List(0),
            },
            capabilities: {'ui.render'},
          );
      for (final path in [
        'missing.css',
        'index.js',
        '../panel.css',
        'https://example.invalid/panel.css',
      ]) {
        expect(() => styles([path]), throwsArgumentError);
      }
      final ordered = ['theme/base.css', 'panel.css'];
      final config = styles(ordered);
      ordered.clear();
      late web_host.WebHostPluginStartMessage start;
      mockHost((method, arguments) async {
        if (method == 'start') {
          start = arguments.first! as web_host.WebHostPluginStartMessage;
        }
        return null;
      });
      final runtime = LocalPluginRuntime(
        configuration: config,
        isCurrent: () => true,
        onStorage: (_) async => null,
      );
      await runtime.start();
      expect(start.css, ['theme/base.css', 'panel.css']);
      runtime.dispose();
    },
  );

  test('UI-only panel never receives snapshot, storage or draft', () async {
    late web_host.WebHostPluginStartMessage start;
    mockHost((method, arguments) async {
      if (method == 'start') {
        start = arguments.first! as web_host.WebHostPluginStartMessage;
      }
      return null;
    });
    final runtime = LocalPluginRuntime(
      configuration: configuration({'ui.render'}),
      isCurrent: () => true,
      onStorage: (_) async => fail('unexpected storage'),
    );
    await runtime.start();
    expect(start.contextJson, '{}');
    expect(start.initialState, isEmpty);
    await native('state', {
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    expect(await runtime.publish('draft.changed', {'text': 'x'}), isFalse);
    await expectLater(
      native('storage', {
        'capability': 'storage.local',
        'method': 'get',
        'key': 'count',
      }),
      throwsA(isA<PlatformException>()),
    );
    runtime.dispose();
  });

  test(
    'ready delivers draft; reload invalidates outstanding storage lease',
    () async {
      final calls = <(String, List<Object?>)>[];
      mockHost((method, arguments) async {
        calls.add((method, arguments));
        return null;
      });
      final storage = Completer<PluginStorageRequest>(),
          release = Completer<void>();
      final runtime = LocalPluginRuntime(
        configuration: configuration(localPluginCapabilities),
        isCurrent: () => true,
        onStorage: (r) async {
          storage.complete(r);
          await release.future;
          return null;
        },
      );
      await runtime.start();
      await native('state', {
        'state': 'ready',
        'capability': 'runtime.lifecycle',
      });
      expect(await runtime.publish('draft.changed', {'text': '草稿'}), isTrue);
      final event = calls.lastWhere((call) => call.$1 == 'event');
      expect(jsonDecode(event.$2[0]! as String)['payload'], {'text': '草稿'});
      await expectLater(
        native('storage', {
          'sessionId': 'other',
          'method': 'get',
          'key': 'count',
          'capability': 'storage.local',
        }),
        throwsA(isA<PlatformException>()),
      );
      final pending = native('storage', {
        'method': 'set',
        'key': 'count',
        'value': '2',
        'capability': 'storage.local',
      });
      final request = await storage.future;
      expect(request.isCurrent(), isTrue);
      await runtime.reload();
      expect(request.isCurrent(), isFalse);
      release.complete();
      await expectLater(pending, throwsA(isA<PlatformException>()));
      runtime.dispose();
    },
  );

  test('missing start channel fails safely and reload recovers', () async {
    mockHost(
      (method, arguments) async => method == 'start'
          ? throw MissingPluginException('private details')
          : null,
    );
    final runtime = LocalPluginRuntime(
      configuration: configuration({'ui.render'}),
      isCurrent: () => true,
      onStorage: (_) async => null,
    );
    addTearDown(runtime.dispose);
    await runtime.start();
    expect(runtime.state.value, PluginRuntimeState.failed);
    expect(runtime.failure, 'start_failed');
    mockHost();
    await runtime.reload();
    await native('state', {
      'run': 2,
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    expect(runtime.state.value, PluginRuntimeState.ready);
    expect(runtime.failure, isNull);
  });

  test('event failure is bounded and reload restores event delivery', () async {
    var reject = false;
    mockHost((method, arguments) async {
      if (method == 'event' && reject) {
        throw PlatformException(code: 'runtime_rejected');
      }
      return null;
    });
    final runtime = LocalPluginRuntime(
      configuration: configuration(localPluginCapabilities),
      isCurrent: () => true,
      onStorage: (_) async => null,
    );
    addTearDown(runtime.dispose);
    await runtime.start();
    await native('state', {
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    reject = true;
    expect(
      await runtime.publish('draft.changed', {'text': 'private'}),
      isFalse,
    );
    expect(runtime.failure, 'event_failed');
    expect(runtime.state.value, PluginRuntimeState.failed);
    reject = false;
    await runtime.reload();
    await native('state', {
      'run': 2,
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    expect(await runtime.publish('draft.changed', {'text': 'new'}), isTrue);
  });

  test('old event rejection cannot fail a reloaded runtime', () async {
    final entered = Completer<void>();
    final oldEvent = Completer<Object?>();
    mockHost((method, arguments) async {
      if (method == 'event') {
        entered.complete();
        return oldEvent.future;
      }
      return null;
    });
    final runtime = LocalPluginRuntime(
      configuration: configuration(localPluginCapabilities),
      isCurrent: () => true,
      onStorage: (_) async => null,
    );
    addTearDown(runtime.dispose);
    await runtime.start();
    await native('state', {
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    final event = runtime.publish('draft.changed', {'text': 'old'});
    await entered.future;
    await runtime.reload();
    await native('state', {
      'run': 2,
      'state': 'ready',
      'capability': 'runtime.lifecycle',
    });
    oldEvent.completeError(PlatformException(code: 'unavailable'));
    expect(await event, isFalse);
    expect(runtime.state.value, PluginRuntimeState.ready);
    expect(runtime.failure, isNull);
  });

  test(
    'malformed inbound messages return safe errors and do not break handler',
    () async {
      mockHost();
      final runtime = LocalPluginRuntime(
        configuration: configuration({'ui.render'}),
        isCurrent: () => true,
        onStorage: (_) async => null,
      );
      addTearDown(runtime.dispose);
      await runtime.start();
      for (final message in <Object?>[
        'null',
        '3',
        '{private',
        '[]',
        '"text"',
        'x' * (localPluginMaxContextUnits + 1),
      ]) {
        await expectLater(
          rawNative('state', message),
          throwsA(
            isA<PlatformException>()
                .having((e) => e.code, 'code', 'invalid_parameters')
                .having((e) => e.message, 'no details', isNull),
          ),
        );
      }
      await native('state', {
        'state': 'ready',
        'capability': 'runtime.lifecycle',
      });
      expect(runtime.state.value, PluginRuntimeState.ready);
    },
  );
}
