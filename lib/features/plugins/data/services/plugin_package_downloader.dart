// 通过受限 HTTPS 请求从链接下载 .tpg 插件包，校验协议、SSRF、重定向、大小上限与超时。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/models/plugin_package.dart';

typedef DownloadPluginPackage = Future<List<int>> Function(Uri url);

/// 远程插件包下载上限（16 MiB），防止恶意或异常响应耗尽内存。
const int maxPluginPackageDownloadBytes = 16 * 1024 * 1024;
const int _maxRedirects = 3;

/// 解析用户输入的插件包链接；仅接受有效 https 公网地址。
Uri parsePluginPackageUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const PluginPackageException('invalid_url', '请输入插件包链接');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.scheme != 'https') {
    throw const PluginPackageException('invalid_url', '请输入有效的 https 插件包链接');
  }
  if (_isForbiddenHostName(uri.host)) {
    throw const PluginPackageException('invalid_url', '不支持从本机或内网地址下载插件包');
  }
  return uri;
}

bool _isForbiddenHostName(String rawHost) {
  final host = rawHost
      .toLowerCase()
      .replaceAll(RegExp(r'^\[|\]$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  if (host.isEmpty ||
      host == 'localhost' ||
      host == 'metadata.google.internal' ||
      host == 'instance-data' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return true;
  }
  final literal = InternetAddress.tryParse(host);
  return literal != null && _isNonPublicAddress(literal);
}

bool _isNonPublicAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return true;
  }
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
    final a = bytes[0];
    final b = bytes[1];
    if (a == 0 || a == 10 || a == 127) return true;
    if (a == 100 && b >= 64 && b <= 127) return true; // CGNAT 100.64.0.0/10
    if (a == 169 && b == 254) return true; // Link-local / Cloud metadata
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    if (a >= 224) return true;
    return false;
  }
  if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
    final allZero = bytes.every((byte) => byte == 0);
    if (allZero) return true; // ::
    if ((bytes[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true; // fe80::/10
    // IPv4-mapped IPv6 ::ffff:a.b.c.d
    final isV4Mapped =
        bytes.sublist(0, 10).every((byte) => byte == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff;
    if (isV4Mapped) {
      return _isNonPublicAddress(
        InternetAddress.fromRawAddress(Uint8List.fromList(bytes.sublist(12))),
      );
    }
  }
  return false;
}

Future<void> _ensurePublicDestination(Uri uri, Duration timeout) async {
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw const PluginPackageException('invalid_url', '仅支持安全的 https 插件包链接');
  }
  if (_isForbiddenHostName(uri.host)) {
    throw const PluginPackageException('invalid_url', '不支持从本机或内网地址下载插件包');
  }
  final resolved = await InternetAddress.lookup(uri.host).timeout(timeout);
  if (resolved.isEmpty || resolved.any(_isNonPublicAddress)) {
    throw const PluginPackageException('invalid_url', '不支持从本机或内网地址下载插件包');
  }
}

/// 从远程链接下载 .tpg 插件包字节，限制协议、重定向、最大体积与超时时间。
Future<List<int>> downloadPluginPackage(
  Uri url, {
  http.Client Function()? clientFactory,
  Duration timeout = const Duration(seconds: 20),
  int maxBytes = maxPluginPackageDownloadBytes,
}) async {
  final client = clientFactory?.call() ?? http.Client();
  try {
    var current = url;
    http.StreamedResponse? response;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (clientFactory == null) {
        await _ensurePublicDestination(current, timeout);
      } else if (current.scheme != 'https' || _isForbiddenHostName(current.host)) {
        throw const PluginPackageException('invalid_url', '仅支持安全的 https 插件包链接');
      }
      final request = http.Request('GET', current)..followRedirects = false;
      final candidate = await client.send(request).timeout(timeout);
      if (candidate.isRedirect ||
          (candidate.statusCode >= 300 && candidate.statusCode < 400)) {
        final location = candidate.headers['location'];
        await candidate.stream.drain<void>();
        if (location == null || location.isEmpty || hop == _maxRedirects) {
          throw const PluginPackageException('download_failed', '插件包下载重定向次数过多或地址无效');
        }
        current = current.resolve(location);
        continue;
      }
      response = candidate;
      break;
    }
    if (response == null) {
      throw const PluginPackageException('download_failed', '无法下载插件包，请检查链接与网络');
    }
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw PluginPackageException(
        'download_failed',
        '下载失败（状态码 ${response.statusCode}）',
      );
    }
    final declaredLength = response.contentLength;
    if (declaredLength != null && declaredLength > maxBytes) {
      await response.stream.drain<void>();
      throw const PluginPackageException('package_too_large', '插件包超过 16 MB 大小限制');
    }
    final bytes = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in response.stream.timeout(timeout)) {
      total += chunk.length;
      if (total > maxBytes) {
        throw const PluginPackageException('package_too_large', '插件包超过 16 MB 大小限制');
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
