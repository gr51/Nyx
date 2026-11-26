// 覆盖真实 MethodChannel 适配器的 scope 过滤、启动失败和 handler 同步清理。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/kernel/kernel_host_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('$kernelHostViewType/17');
  const codec = StandardMethodCodec();
  late KernelHostPlatform platform;
  late KernelHostScope scope;
  late List<MethodCall> calls;
  late List<String> received;
  var closures = 0;

  Future<ByteData?> fromNative(String method, Map<String, Object?> args) async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(channel.name, codec.encodeMethodCall(MethodCall(method, args)),
        response.complete);
    return response.future;
  }

  Future<bool> start() => platform.start(viewId: 17, scope: scope, features: {'state.v1'},
      receive: (raw) async { received.add(raw); return raw; }, onClosed: () { closures++; });

  setUp(() {
    platform = KernelHostPlatform();
    scope = KernelHostScope(sessionId: 'session-platform', epoch: 3);
    calls = [];
    received = [];
    closures = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'start' || call.method == 'send' ? true : null;
    });
  });
  tearDown(() async {
    await platform.close();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('missing plugin closes handler and reports startup false', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      throw MissingPluginException();
    });
    expect(await start(), isFalse);
    expect(closures, 1);
    expect(await fromNative('receive', {...scope.toMap(), 'raw': '{}'}), isNull);
    expect(received, isEmpty);
    expect(calls.map((call) => call.method), ['start', 'close']);
  });

  test('initial activation error removes handler and closes native lease', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'start') {
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    final pending = platform.start(viewId: 17, scope: scope, features: {'state.v1'},
        receive: (raw) async => raw, onClosed: () { closures++; });
    expect(await pending, isFalse);
    expect(closures, 1);
    expect(await fromNative('closed', scope.toMap()), isNull);
    expect(closures, 1);
    expect(calls.last.method, 'close');
  });

  test('closed notification must match session epoch and frame', () async {
    expect(await start(), isTrue);
    await fromNative('closed', {...scope.toMap(), 'epoch': 2});
    await fromNative('closed', {...scope.toMap(), 'sessionId': 'session-other'});
    await fromNative('closed', {...scope.toMap(), 'frameId': 'f:old'});
    expect(closures, 0);
    expect(await platform.send('{}'), isTrue);
    await fromNative('closed', scope.toMap());
    expect(closures, 1);
    expect(await fromNative('receive', {...scope.toMap(), 'raw': '{}'}), isNull);
    expect(await platform.send('{}'), isFalse);
    expect(calls.where((call) => call.method == 'close').length, 1);
  });

  test('close during native start never returns successful attach', () async {
    final entered = Completer<void>();
    final gate = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'start') {
        entered.complete();
        return gate.future;
      }
      return null;
    });
    final pending = start();
    await entered.future;
    expect(await start(), isFalse);
    final closeA = platform.close();
    final closeB = platform.close();
    expect(identical(closeA, closeB), isTrue);
    await closeA;
    gate.complete(true);
    expect(await pending, isFalse);
    expect(await fromNative('receive', {...scope.toMap(), 'raw': '{}'}), isNull);
    expect(calls.where((call) => call.method == 'start').length, 1);
    expect(calls.where((call) => call.method == 'close').length, 1);
  });

  test('raw JSON is not decoded or canonicalized on the transport', () async {
    expect(await start(), isTrue);
    const raw = '{"id":"one","id":"two","text":"\\n\\r"}';
    final response = await fromNative('receive', {...scope.toMap(), 'raw': raw});
    expect(received, [raw]);
    expect((codec.decodeEnvelope(response!) as Map)['raw'], raw);
  });

  test('receive completion after close cannot send a late response', () async {
    final gate = Completer<String>();
    final entered = Completer<void>();
    expect(await platform.start(viewId: 17, scope: scope, features: {'state.v1'},
      receive: (raw) { entered.complete(); return gate.future; }, onClosed: () {}), isTrue);
    final response = fromNative('receive', {...scope.toMap(), 'raw': '{}'});
    await entered.future;
    await platform.close();
    gate.complete('{}');
    final envelope = await response;
    expect(codec.decodeEnvelope(envelope!), isNull);
  });
}
