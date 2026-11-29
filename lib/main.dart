// 初始化 Flutter 并启动应用，等待首帧与原生启动画面交接。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'core/platform/nyx_http_overrides.dart';
import 'core/platform/nyx_splash_handoff.dart';
import 'features/appearance/data/repositories/local_appearance_repository.dart';

export 'app/app.dart' show NyxApp;

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  await NyxHttpOverrides.installAndSync();
  AppLifecycleListener(
    onResume: () => unawaited(NyxHttpOverrides.refreshSystemProxy()),
  );
  final nativeSplashExit = defaultTargetPlatform == TargetPlatform.android
      ? NyxSplashHandoff.waitForNativeExit()
      : Future<void>.value();
  runApp(
    NyxApp(
      appearanceRepository: const LocalAppearanceRepository(),
      entranceReady: Future.wait([
        binding.waitUntilFirstFrameRasterized,
        nativeSplashExit,
      ]),
    ),
  );
}
