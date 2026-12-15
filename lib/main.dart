// 初始化 Flutter 与平台能力，配置全局异常采集并在备份恢复后装配应用外壳。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'app/widgets/startup_recovery_gate.dart';
import 'core/diagnostics/nyx_crash_log_store.dart';
import 'core/diagnostics/nyx_perf_trace.dart';
import 'core/platform/nyx_http_overrides.dart';
import 'core/platform/nyx_splash_handoff.dart';
import 'features/appearance/data/repositories/local_appearance_repository.dart';
import 'features/backup/data/repositories/local_backup_repository.dart';
import 'features/model_settings/data/services/bundled_tokenizer_provider.dart';
import 'features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';

export 'app/app.dart' show NyxApp;

void _installGlobalErrorHandlers() {
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    NyxCrashLogStore.instance.record(
      'FlutterError (${details.library ?? 'framework'})',
      details.exception,
      details.stack,
    );
    if (previousFlutterError != null) {
      previousFlutterError(details);
    } else if (kDebugMode) {
      FlutterError.presentError(details);
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    NyxCrashLogStore.instance.record('PlatformDispatcher', error, stack);
    return !kDebugMode;
  };
  if (!kDebugMode) {
    ErrorWidget.builder = (details) {
      NyxCrashLogStore.instance.record(
        'ErrorWidget',
        details.exception,
        details.stack,
      );
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('该区域暂时无法显示', textAlign: TextAlign.center),
        ),
      );
    };
  }
}

void main() {
  nyxPerfTrace('main.enter');
  final binding = WidgetsFlutterBinding.ensureInitialized();
  if (nyxPerfTraceEnabled) {
    binding.addTimingsCallback((timings) {
      for (final timing in timings) {
        if (timing.buildDuration.inMilliseconds >= 24 ||
            timing.rasterDuration.inMilliseconds >= 24 ||
            timing.totalSpan.inMilliseconds >= 40) {
          nyxPerfTrace('frame.slow', {
            'buildMs': timing.buildDuration.inMilliseconds,
            'rasterMs': timing.rasterDuration.inMilliseconds,
            'totalMs': timing.totalSpan.inMilliseconds,
            'vsyncOverheadMs': timing.vsyncOverhead.inMilliseconds,
          });
        }
      }
    });
  }
  // 限制 Flutter 图片解码缓存上限，避免多张重型角色卡切换时原生堆持续膨胀。
  PaintingBinding.instance.imageCache
    ..maximumSize = 80
    ..maximumSizeBytes = 64 * 1024 * 1024;
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  _installGlobalErrorHandlers();
  final proxyReady = _initializeNetworkProxy();
  unawaited(proxyReady.then((_) => nyxPerfTrace('startup.proxy.ready')));
  // 词表在后台隔离区加载，不阻塞首帧；就绪前计量明确退回估算。
  final tokenizerProvider = BundledTokenizerProvider(
    onError: (error, stack) => FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'bundled tokenizer',
        context: ErrorDescription('while loading the bundled tokenizers'),
      ),
    ),
  );
  ChatWorldbookTokenizerProviders.current = tokenizerProvider;
  // 重试沿用仓库中的恢复进度，包括已经开始的事务清理。
  late final recoveryRepository = LocalBackupRepository();
  // 仅在业务外壳装配时订阅交接；恢复界面可以先交付 Flutter 首帧。
  late final entranceReady = Future.wait<void>([
    binding.waitUntilFirstFrameRasterized,
    if (defaultTargetPlatform == TargetPlatform.android)
      NyxSplashHandoff.waitForNativeExit(),
  ]);
  nyxPerfTrace('startup.runApp');
  unawaited(
    binding.waitUntilFirstFrameRasterized.then(
      (_) => nyxPerfTrace('startup.firstFrameRasterized'),
    ),
  );
  runApp(
    StartupRecoveryGate(
      recover: () async {
        await proxyReady;
        await recoveryRepository.recoverInterruptedRestore();
      },
      buildApp: (_) => NyxApp(
        appearanceRepository: const LocalAppearanceRepository(),
        entranceReady: entranceReady,
        tokenizerProvider: tokenizerProvider,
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
