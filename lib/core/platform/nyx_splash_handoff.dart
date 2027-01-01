// 通过平台通道等待 Android 系统启动画面退出，衔接 Flutter 入场。
import 'package:flutter/services.dart';

/// Resolves when Android has removed its system splash overlay.
class NyxSplashHandoff {
  static const _channel = MethodChannel('app.nyx/splash_handoff');

  static Future<void> waitForNativeExit() async {
    await _channel.invokeMethod<void>('waitForExit');
  }
}
