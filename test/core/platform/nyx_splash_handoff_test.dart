// 验证启动画面交接通过平台通道等待 Android 退出回调。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/nyx_splash_handoff.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.nyx/splash_handoff');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('waits for the Android splash exit callback', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'waitForExit');
          called = true;
          return null;
        });

    await NyxSplashHandoff.waitForNativeExit();

    expect(called, isTrue);
  });
}
