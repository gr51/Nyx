// 初始化 Flutter 与平台能力，完成备份恢复后再装配应用外壳。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'app/widgets/startup_recovery_gate.dart';
import 'core/platform/nyx_http_overrides.dart';
import 'core/platform/nyx_splash_handoff.dart';
import 'features/appearance/data/repositories/local_appearance_repository.dart';
import 'features/backup/data/repositories/local_backup_repository.dart';

export 'app/app.dart' show NyxApp;

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final proxyReady = _initializeNetworkProxy();
  // 重试沿用仓库中的恢复进度，包括已经开始的事务清理。
  late final recoveryRepository = LocalBackupRepository();
  // 仅在业务外壳装配时订阅交接；恢复界面可以先交付 Flutter 首帧。
  late final entranceReady = Future.wait<void>([
    binding.waitUntilFirstFrameRasterized,
    if (defaultTargetPlatform == TargetPlatform.android)
      NyxSplashHandoff.waitForNativeExit(),
  ]);
  runApp(
    StartupRecoveryGate(
      recover: () async {
        await proxyReady;
        await recoveryRepository.recoverInterruptedRestore();
      },
      buildApp: (_) => NyxApp(
        appearanceRepository: const LocalAppearanceRepository(),
        entranceReady: entranceReady,
      ),
    ),
  );
}

Future<void> _initializeNetworkProxy() async {
  await NyxHttpOverrides.installAndSync();
  AppLifecycleListener(
    onResume: () => unawaited(NyxHttpOverrides.refreshSystemProxy()),
  );
}
