// 初始化 Flutter 并启动应用，等待首帧与原生启动画面交接。
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'core/platform/nyx_splash_handoff.dart';
import 'core/storage/sqflite_document_store.dart';
import 'features/appearance/data/repositories/local_appearance_repository.dart';
import 'features/stories/data/repositories/sqlite_session_runtime_repository.dart';

export 'app/app.dart' show NyxApp;

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final nativeSplashExit = defaultTargetPlatform == TargetPlatform.android
      ? NyxSplashHandoff.waitForNativeExit()
      : Future<void>.value();
  runApp(
    NyxApp(
      appearanceRepository: const LocalAppearanceRepository(),
      sessionRuntimeRepository: SqliteSessionRuntimeRepository(
        SqfliteDocumentStore(singleInstance: false),
      ),
      entranceReady: Future.wait([
        binding.waitUntilFirstFrameRasterized,
        nativeSplashExit,
      ]),
    ),
  );
}
