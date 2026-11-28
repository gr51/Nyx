// 验证插件平台协议的能力隔离、真实事件载荷与跨代存储提交守卫。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$localPluginViewType/17');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final scope = {
    'sessionId': 's',
    'instanceId': 'i',
    'sessionEpoch': 3,
    'run': 1,
  };
  Future<dynamic> native(String method, Map<String, Object?> msg) async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall(method, jsonEncode({...scope, ...msg})),
      ),
      response.complete,
    );
    return channel.codec.decodeEnvelope((await response.future)!);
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
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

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
      Map<dynamic, dynamic>? start;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') start = call.arguments as Map;
        return null;
      });
      final runtime = LocalPluginRuntime(
        configuration: config,
        isCurrent: () => true,
        onStorage: (_) async => null,
      );
      await runtime.attach(17);
      expect(start!['css'], ['theme/base.css', 'panel.css']);
      runtime.dispose();
    },
  );

  test('UI-only panel never receives snapshot, storage or draft', () async {
    Map<dynamic, dynamic>? started;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'start') started = call.arguments as Map;
      return null;
    });
    final runtime = LocalPluginRuntime(
      configuration: configuration({'ui.render'}),
      isCurrent: () => true,
      onStorage: (_) async => fail('unexpected storage'),
    );
    await runtime.attach(17);
    expect(started!['contextJson'], '{}');
    expect(started!['initialState'], isEmpty);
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
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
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
      expect(jsonDecode(calls.last.arguments as String)['payload'], {
        'text': '草稿',
      });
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
    final runtime = LocalPluginRuntime(
      configuration: configuration({'ui.render'}),
      isCurrent: () => true,
      onStorage: (_) async => null,
    );
    addTearDown(runtime.dispose);
    await runtime.attach(17);
    expect(runtime.state.value, PluginRuntimeState.failed);
    expect(runtime.failure, 'start_failed');
    messenger.setMockMethodCallHandler(channel, (_) async => null);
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
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'event' && reject) {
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
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'event') {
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
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      final runtime = LocalPluginRuntime(
        configuration: configuration({'ui.render'}),
        isCurrent: () => true,
        onStorage: (_) async => null,
      );
      addTearDown(runtime.dispose);
      await runtime.attach(17);
      for (final message in <Object?>[
        null,
        3,
        '{private',
        '[]',
        'null',
        'x' * (localPluginMaxContextUnits + 1),
      ]) {
        final response = Completer<ByteData?>();
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('state', message)),
          response.complete,
        );
        final envelope = await response.future;
        expect(
          () => channel.codec.decodeEnvelope(envelope!),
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
