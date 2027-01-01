import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_update_installer.dart';

final class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.updateAvailable,
    required this.releaseUrl,
    this.apkDownloadUrl,
    this.apkSha256,
    this.apkSize,
    this.releaseNotes = '',
  });

  final String currentVersion;
  final String latestVersion;
  final bool updateAvailable;
  final String releaseUrl;
  final String? apkDownloadUrl;
  final String? apkSha256;
  final int? apkSize;
  final String releaseNotes;
}

final class AppUpdateCheckException implements Exception {
  const AppUpdateCheckException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class AppUpdateChecker {
  static const defaultReleaseApiUrl =
      'https://api.github.com/repos/gr51/Nyx/releases/latest';
  static const releasesUrl = 'https://github.com/gr51/Nyx/releases';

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
    final AppInstalledVersion? installed;
    try {
      installed = await AppUpdateInstaller.installedVersion();
    } on AppUpdateInstallException {
      throw const AppUpdateCheckException('无法读取当前安装包版本');
    }
    if (installed == null) {
      throw const AppUpdateCheckException('无法读取当前安装包版本');
    }
    final current = installed.name;
    final http.Response response;
    final client = http.Client();
    try {
      response = await client
          .get(
            Uri.parse(defaultReleaseApiUrl),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Nyx-App/$current',
            },
          )
          .timeout(timeout);
    } on Exception {
      throw const AppUpdateCheckException('网络连接失败，请检查网络后重试');
    } finally {
      client.close();
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const AppUpdateCheckException('GitHub 接口请求过于频繁，请稍后再试');
    }
    if (response.statusCode == 404) {
      throw const AppUpdateCheckException('未找到发布信息');
    }
    if (response.statusCode != 200) {
      throw AppUpdateCheckException('检查更新失败（HTTP ${response.statusCode}）');
    }
    final Object? release;
    try {
      release = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const AppUpdateCheckException('更新信息格式不正确');
    }
    if (release is! Map<String, Object?>) {
      throw const AppUpdateCheckException('更新信息格式不正确');
    }
    if (release['draft'] == true || release['prerelease'] == true) {
      throw const AppUpdateCheckException('最新版本尚未正式发布');
    }
    final tag = release['tag_name'];
    if (tag is! String) {
      throw const AppUpdateCheckException('更新信息缺少版本号');
    }
    final latest = tag.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final available = _compareVersions(latest, current) > 0;
    final asset = _resolveApk(release['assets'], tag);
    final notes = release['body'];
    return AppUpdateInfo(
      currentVersion: current,
      latestVersion: latest,
      updateAvailable: available,
      releaseUrl: '$releasesUrl/tag/${Uri.encodeComponent(tag)}',
      apkDownloadUrl: asset?.url,
      apkSha256: asset?.hash,
      apkSize: asset?.size,
      releaseNotes: notes is String ? notes.trim() : '',
    );
  }

  static ({String url, String hash, int size})? _resolveApk(
    Object? assets,
    String tag,
  ) {
    if (assets is! List) return null;
    final apks = assets.whereType<Map<String, Object?>>().where((asset) {
      final name = asset['name'];
      return name is String && name.toLowerCase().endsWith('.apk');
    });
    if (apks.length != 1) return null;
    final apk = apks.single;
    final url = apk['browser_download_url'];
    final size = apk['size'];
    if (url is! String || !url.startsWith('$releasesUrl/download/$tag/')) {
      return null;
    }
    if (size is! int || size <= 0) return null;
    final digest = apk['digest'];
    if (digest is! String ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
      return null;
    }
    final hash = digest.substring(7).toLowerCase();
    return (url: url, hash: hash, size: size);
  }

  static int _compareVersions(String latest, String current) {
    final remote = _parseVersion(latest);
    final local = _parseVersion(current);
    for (var index = 0; index < remote.length; index++) {
      final order = remote[index].compareTo(local[index]);
      if (order != 0) return order;
    }
    return 0;
  }

  static List<int> _parseVersion(String value) {
    if (!RegExp(r'^\d{1,9}\.\d{1,9}\.\d{1,9}$').hasMatch(value)) {
      throw const AppUpdateCheckException('版本号格式不正确');
    }
    return value.split('.').map(int.parse).toList();
  }
}
