// 通过受限 HTTP 请求从链接下载 .tpg 插件包，校验协议、大小上限与超时。
import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/models/plugin_package.dart';
import 'plugin_archive_validator.dart';

typedef DownloadPluginPackage = Future<List<int>> Function(Uri url);

/// 解析用户输入的插件包链接；仅接受 http / https 有效地址。
Uri parsePluginPackageUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const PluginPackageException('invalid_url', '请输入插件包链接');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw const PluginPackageException('invalid_url', '请输入有效的 http 或 https 链接');
  }
  return uri;
}

/// 从远程链接下载 .tpg 插件包字节，限制最大体积与超时时间。
Future<List<int>> downloadPluginPackage(
  Uri url, {
  http.Client Function()? clientFactory,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final client = clientFactory?.call() ?? http.Client();
  try {
    final request = http.Request('GET', url);
    final response = await client.send(request).timeout(timeout);
    if (response.statusCode != 200) {
      throw PluginPackageException(
        'download_failed',
        '下载失败（状态码 ${response.statusCode}）',
      );
    }
    final maxBytes = const PluginPackageLimits().archiveBytes;
    if ((response.contentLength ?? 0) > maxBytes) {
      throw const PluginPackageException('size', '插件包超出大小上限');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(timeout)) {
      if (chunk.length > maxBytes - bytes.length) {
        throw const PluginPackageException('size', '插件包超出大小上限');
      }
      bytes.add(chunk);
    }
    final result = bytes.takeBytes();
    if (result.isEmpty) {
      throw const PluginPackageException('invalid_package', '下载的文件为空');
    }
    return result;
  } on PluginPackageException {
    rethrow;
  } on TimeoutException {
    throw const PluginPackageException('download_timeout', '下载超时，请检查网络后重试');
  } catch (_) {
    throw const PluginPackageException('download_failed', '无法下载插件包，请检查链接与网络');
  } finally {
    client.close();
  }
}
