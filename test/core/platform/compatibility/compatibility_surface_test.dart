// 验证独立兼容面的会话租约、原生命令和只读 fake 镜像契约。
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
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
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

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('claims one surface per session and releases the lease on dispose', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => true);
    final first = surface('session');
    final second = surface('session');
    expect(await first.attach(23), isTrue);
    expect(await second.attach(23), isFalse);
    expect(second.failure, isNotNull);
    first.dispose();
    expect(await second.attach(23), isTrue);
    second.dispose();
  });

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
      {'id': 'message-1', 'document': document},
    ]);
    expect(await host.destroyFrame('unknown'), isFalse);
    final mirror = await host.readFakeMirror('message-1');
    expect(mirror?.mode, 'offline');
    expect(mirror?.counter, 1);
    expect(mirror?.messageCount, 1);
    expect(calls.last.method, 'readFakeMirror');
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

  test('unavailable channels and invalid native replies stay classified', () async {
    final unavailable = surface('unavailable-session');
    expect(await unavailable.attach(23), isFalse);
    expect(unavailable.failure, CompatibilityIssue.unavailable);
    unavailable.dispose();

    messenger.setMockMethodCallHandler(channel, (_) async => 'unexpected');
    final invalid = surface('invalid-session');
    expect(await invalid.attach(23), isFalse);
    expect(invalid.failure, CompatibilityIssue.failed);
    invalid.dispose();
  });
}
