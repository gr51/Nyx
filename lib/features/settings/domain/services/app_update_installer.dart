// 调起 Android 系统安装器：通过平台通道把已下载 APK 的私有路径交给原生 FileProvider 安装。
import 'package:flutter/services.dart';

final class AppUpdateInstallException implements Exception {
  const AppUpdateInstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class AppUpdateInstaller {
  static const _channel = MethodChannel('app.nyx/app_update');

  /// 调起系统安装确认界面安装 [filePath] 指向的 APK。
  /// Android 8+ 若未授权「安装未知来源应用」，系统会先弹出授权页。
  static Future<void> install(String filePath) async {
    try {
      await _channel.invokeMethod<void>('installApk', {'path': filePath});
    } on PlatformException catch (error) {
      throw AppUpdateInstallException(error.message ?? '无法调起安装');
    } on MissingPluginException {
      throw const AppUpdateInstallException('当前平台不支持应用内安装');
    }
  }
}
