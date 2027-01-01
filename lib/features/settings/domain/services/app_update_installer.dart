// 调起 Android 系统安装器：通过平台通道把已下载 APK 的私有路径交给原生 FileProvider 安装。
import 'package:flutter/services.dart';

final class AppInstalledVersion {
  const AppInstalledVersion({required this.name, required this.code});

  final String name;
  final int code;
}

final class AppUpdateInstallException implements Exception {
  const AppUpdateInstallException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

abstract final class AppUpdateInstaller {
  static const _channel = MethodChannel('app.nyx/app_update');

  static Future<AppInstalledVersion?> installedVersion() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getInstalledVersion',
      );
      final name = result?['versionName'];
      final code = result?['versionCode'];
      if (name is! String || name.trim().isEmpty || code is! int || code <= 0) {
        return null;
      }
      return AppInstalledVersion(name: name.trim(), code: code);
    } on PlatformException catch (error) {
      throw AppUpdateInstallException(error.message ?? '无法读取当前版本');
    } on MissingPluginException {
      throw const AppUpdateInstallException('当前平台不支持应用内更新');
    }
  }

  /// 调起系统安装确认界面安装 [filePath] 指向的 APK。
  /// Android 8+ 若未授权「安装未知来源应用」，系统会先弹出授权页。
  static Future<bool> install(
    String filePath, {
    required String expectedVersion,
    required bool Function() canLaunch,
  }) async {
    try {
      final validation = await _channel.invokeMethod<int>('validateApk', {
        'path': filePath,
        'expectedVersion': expectedVersion,
      });
      if (!canLaunch()) return false;
      if (validation == null) {
        throw const AppUpdateInstallException('未能验证安装包');
      }
      await _channel.invokeMethod<void>('installApk', {'validation': validation});
      return true;
    } on PlatformException catch (error) {
      throw AppUpdateInstallException(
        error.message ?? '无法调起安装',
        code: error.code,
      );
    } on MissingPluginException {
      throw const AppUpdateInstallException('当前平台不支持应用内安装');
    }
  }
}
