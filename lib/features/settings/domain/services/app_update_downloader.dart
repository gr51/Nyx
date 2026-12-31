// 应用内 APK 下载：把更新包流式写入应用私有目录并回报进度，供设置页更新卡片使用。
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

final class AppUpdateDownloadProgress {
  const AppUpdateDownloadProgress({this.received = 0, this.total});

  final int received;
  final int? total;

  double? get fraction =>
      total == null || total! <= 0 ? null : received / total!;
}

final class AppUpdateDownloadException implements Exception {
  const AppUpdateDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class AppUpdateDownloader {
  /// 把 [url] 指向的 APK 下载到应用私有文件目录，返回本地文件路径。
  /// 通过 [onProgress] 回调累计字节数与总大小（可能未知）。
  static Future<File> download(
    String url, {
    void Function(AppUpdateDownloadProgress progress)? onProgress,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    final uri = Uri.parse(url);
    if (!uri.isScheme('https') && !uri.isScheme('http')) {
      throw const AppUpdateDownloadException('下载地址无效');
    }
    final client = http.Client();
    try {
      final request = http.Request('GET', uri);
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        throw AppUpdateDownloadException('下载失败（HTTP ${response.statusCode}）');
      }
      final dir = await getApplicationDocumentsDirectory();
      final updatesDir = Directory('${dir.path}/updates');
      if (!updatesDir.existsSync()) {
        updatesDir.createSync(recursive: true);
      }
      final file = File('${updatesDir.path}/nyx-update.apk');
      final sink = file.openWrite();
      final total = response.contentLength;
      var received = 0;
      onProgress?.call(AppUpdateDownloadProgress(received: 0, total: total));
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(
            AppUpdateDownloadProgress(received: received, total: total),
          );
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0) {
        throw const AppUpdateDownloadException('下载内容为空');
      }
      return file;
    } on AppUpdateDownloadException {
      rethrow;
    } on TimeoutException {
      throw const AppUpdateDownloadException('下载超时，请检查网络后重试');
    } on Exception {
      throw const AppUpdateDownloadException('下载失败，请检查网络后重试');
    } finally {
      client.close();
    }
  }
}
