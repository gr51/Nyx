// 应用更新检测：读取当前版本，访问 GitHub Release API 并按语义化版本比较，返回是否需要升级。
import 'dart:convert';

import 'package:http/http.dart' as http;

final class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.updateAvailable,
    required this.releaseUrl,
    this.apkDownloadUrl,
    this.releaseNotes = '',
  });

  final String currentVersion;
  final String latestVersion;
  final bool updateAvailable;
  final String releaseUrl;
  final String? apkDownloadUrl;
  final String releaseNotes;
}

final class AppUpdateCheckException implements Exception {
  const AppUpdateCheckException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class AppUpdateChecker {
  /// 默认 GitHub Release API 地址（由 Nyx 仓库维护）。
  static const defaultReleaseApiUrl =
      'https://api.github.com/repos/gr51/Nyx/releases/latest';

  /// 内置当前版本（与 pubspec.yaml 的 version 字段保持一致）。
  static const currentVersion = '0.2.6';

  /// 启动时静默检查更新；仅当有新版本时才返回结果，否则返回 null。
  static Future<AppUpdateInfo?> checkOnLaunch({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final info = await check(timeout: timeout);
      return info.updateAvailable ? info : null;
    } on Exception {
      return null;
    }
  }

  static Future<AppUpdateInfo> check({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse(defaultReleaseApiUrl);
    if (!uri.isScheme('https') && !uri.isScheme('http')) {
      throw const AppUpdateCheckException('更新清单地址无效');
    }
    final http.Response response;
    try {
      response = await http
          .get(
            uri,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Nyx-App/$currentVersion',
            },
          )
          .timeout(timeout);
    } on Exception {
      throw const AppUpdateCheckException('网络连接失败，请检查网络后重试');
    }
    if (response.statusCode == 403) {
      throw const AppUpdateCheckException('GitHub 接口请求过于频繁，请稍后再试');
    }
    if (response.statusCode == 404) {
      throw const AppUpdateCheckException('未找到发布信息');
    }
    if (response.statusCode != 200) {
      throw AppUpdateCheckException('检查更新失败（HTTP ${response.statusCode}）');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const AppUpdateCheckException('更新信息格式不正确');
    }
    if (decoded is! Map<String, Object?>) {
      throw const AppUpdateCheckException('更新信息格式不正确');
    }
    final release = decoded;
    if (release['draft'] == true) {
      throw const AppUpdateCheckException('最新版本尚未发布');
    }
    final tagName = (release['tag_name'] as String?)?.trim() ?? '';
    final latestVersion =
        tagName.startsWith('v') ? tagName.substring(1) : tagName;
    final releaseUrl = (release['html_url'] as String?)?.trim() ??
        'https://github.com/gr51/Nyx/releases';
    final releaseNotes = (release['body'] as String?)?.trim() ?? '';
    if (latestVersion.isEmpty) {
      throw const AppUpdateCheckException('更新信息缺少版本号');
    }
    final apkDownloadUrl = _resolveApkUrl(release['assets']);
    final available = _compareVersions(latestVersion, currentVersion) > 0;
    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      updateAvailable: available,
      releaseUrl: releaseUrl,
      apkDownloadUrl: apkDownloadUrl,
      releaseNotes: releaseNotes,
    );
  }

  /// 从 release assets 里挑出 APK 的直链地址；没有则返回 null。
  static String? _resolveApkUrl(Object? assets) {
    if (assets is! List) return null;
    for (final asset in assets) {
      if (asset is! Map<String, Object?>) continue;
      final name = (asset['name'] as String?) ?? '';
      if (!name.toLowerCase().endsWith('.apk')) continue;
      final url = (asset['browser_download_url'] as String?)?.trim();
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// 语义化版本比较：a > b 返回正数，相等返回 0，a < b 返回负数。
  static int _compareVersions(String a, String b) {
    final pa = _parseVersion(a);
    final pb = _parseVersion(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i] - pb[i];
    }
    return 0;
  }

  static List<int> _parseVersion(String value) {
    final core = value.split('+').first.split('-').first.trim();
    final segments = core.split('.');
    final result = <int>[0, 0, 0];
    for (var i = 0; i < segments.length && i < 3; i++) {
      result[i] = int.tryParse(segments[i]) ?? 0;
    }
    return result;
  }
}
