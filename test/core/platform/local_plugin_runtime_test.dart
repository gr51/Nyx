// 验证插件平台协议的能力隔离、真实事件载荷与跨代存储提交守卫。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/core/platform/generated/web_host.g.dart' as web_host;

const _viewSuffix = '.17';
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

  void mockHost([
    Future<Object?> Function(String method, List<Object?> arguments)? override,
  ]) {
    hostCalls = [];
    hostOverride = override;
    for (final method in ['start', 'event', 'generationDelta', 'stop']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_hostPrefix$method$_viewSuffix',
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

  void clearMocks() {
    hostCalls = [];
    hostOverride = null;
    for (final method in ['start', 'event', 'generationDelta', 'stop']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_hostPrefix$method$_viewSuffix',
          web_host.NyxPluginHostApi.pigeonChannelCodec,
        ),
        null,
      );
    }
  }

  Future<Object?> rawNative(String method, Object? message) async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      '$_callbackPrefix$method$_viewSuffix',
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
      await runtime.attach(17);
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
    await runtime.attach(17);
    expect(start.contextJson, '{}');
    expect(start.initialState, isEmpty);
    await native('state', {'state': 'ready', 'capability': 'ui.render'});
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
      await runtime.attach(17);
      await native('state', {'state': 'ready', 'capability': 'ui.render'});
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
    await runtime.attach(17);
    expect(runtime.state.value, PluginRuntimeState.failed);
    expect(runtime.failure, 'start_failed');
    mockHost();
    await runtime.reload();
    await native('state', {
      'run': 2,
      'state': 'ready',
      'capability': 'ui.render',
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
    await runtime.attach(17);
    await native('state', {'state': 'ready', 'capability': 'ui.render'});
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
      'capability': 'ui.render',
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
    await runtime.attach(17);
    await native('state', {'state': 'ready', 'capability': 'ui.render'});
    final event = runtime.publish('draft.changed', {'text': 'old'});
    await entered.future;
    await runtime.reload();
    await native('state', {
      'run': 2,
      'state': 'ready',
      'capability': 'ui.render',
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
      await runtime.attach(17);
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
      await native('state', {'state': 'ready', 'capability': 'ui.render'});
      expect(runtime.state.value, PluginRuntimeState.ready);
    },
  );
}
