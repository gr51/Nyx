import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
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

final class AppUpdateDownloader {
  http.Client? _activeClient;

  void cancel() {
    _activeClient?.close();
    _activeClient = null;
  }

  Future<File> download(
    String url, {
    required int expectedSize,
    required String expectedSha256,
    void Function(AppUpdateDownloadProgress progress)? onProgress,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        !uri.path.startsWith('/gr51/Nyx/releases/download/')) {
      throw const AppUpdateDownloadException('下载地址无效');
    }
    if (expectedSize <= 0 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha256)) {
      throw const AppUpdateDownloadException('发布包校验信息无效');
    }
    if (_activeClient != null) {
      throw const AppUpdateDownloadException('已有更新下载正在进行');
    }
    final client = http.Client();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _activeClient = client;
    void ensureActive() {
      if (!identical(_activeClient, client)) {
        throw const AppUpdateDownloadException('下载已取消');
      }
    }

    File? partialFile;
    try {
      final temporaryDirectory = await getTemporaryDirectory();
      final updatesDirectory = Directory('${temporaryDirectory.path}/updates');
      final file = File('${updatesDirectory.path}/nyx-update-$expectedSha256.apk');
      partialFile = File('${file.path}.$id.partial');
      await updatesDirectory.create(recursive: true);
      ensureActive();

      final response = await client
          .send(http.Request('GET', uri))
          .timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw AppUpdateDownloadException(
          '下载失败（HTTP ${response.statusCode}）',
        );
      }
      if (response.contentLength != null &&
          response.contentLength != expectedSize) {
        throw const AppUpdateDownloadException('下载包大小与发布信息不符');
      }

      final sink = partialFile.openWrite();
      var received = 0;
      try {
        await sink.addStream(
          response.stream.timeout(timeout).map((chunk) {
            ensureActive();
            received += chunk.length;
            if (received > expectedSize) {
              throw const AppUpdateDownloadException('下载包超过发布文件大小');
            }
            onProgress?.call(
              AppUpdateDownloadProgress(received: received, total: expectedSize),
            );
            return chunk;
          }),
        );
        await sink.flush();
      } finally {
        await sink.close();
      }
      ensureActive();
      if (received != expectedSize) {
        throw const AppUpdateDownloadException('下载包不完整，请重试');
      }
      final fileDigest =
          (await sha256.bind(partialFile.openRead()).single).toString();
      if (fileDigest != expectedSha256) {
        throw const AppUpdateDownloadException('下载包 SHA-256 校验失败');
      }
      ensureActive();
      await partialFile.rename(file.path);
      partialFile = null;
      return file;
    } on AppUpdateDownloadException {
      rethrow;
    } on TimeoutException {
      throw const AppUpdateDownloadException('下载超时，请检查网络后重试');
    } on http.ClientException {
      throw const AppUpdateDownloadException('下载已取消或网络连接失败');
    } on IOException {
      throw const AppUpdateDownloadException('下载失败，请检查存储空间和网络后重试');
    } on Exception {
      throw const AppUpdateDownloadException('下载失败，请检查网络后重试');
    } finally {
      client.close();
      if (identical(_activeClient, client)) _activeClient = null;
      if (partialFile != null) await _discardPartialFile(partialFile);
    }
  }

  static Future<void> _discardPartialFile(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      return;
    }
  }
}
