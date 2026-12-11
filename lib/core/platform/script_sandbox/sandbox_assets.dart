// 分隔卡片静态素材和宿主审核的脚本清单，未登记的资源默认拒绝。
import 'dart:typed_data';

import 'sandbox_failure.dart';
import 'sandbox_script_assets.dart';

const compatibilityAssetOrigin = 'https://nyx-compat-assets.invalid';
const compatibilityMaxAssetBytes = 16 * 1024 * 1024;
const compatibilityMaxTotalAssetBytes = 64 * 1024 * 1024;

final _assetPath = RegExp(
  r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*$',
);
const compatibilityAssetMimeTypes = {
  'css': 'text/css',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'svg': 'image/svg+xml',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'woff': 'font/woff',
  'woff2': 'font/woff2',
};

bool isCompatibilityAssetPath(String path) =>
    path.length <= 240 &&
    _assetPath.hasMatch(path) &&
    compatibilityAssetMimeTypes.containsKey(path.split('.').last);

bool isCompatibilityAlias(String url) {
  if (url.length > 512 ||
      !RegExp(r'^https://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*$').hasMatch(url) ||
      url.split('/').any((part) => part == '.' || part == '..')) {
    return false;
  }
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      !uri.pathSegments.any((part) => part == '.' || part == '..') &&
      uri.origin != compatibilityAssetOrigin &&
      uri.origin != compatibilityScriptAssetOrigin;
}

class SandboxAssets {
  SandboxAssets({
    Map<String, Uint8List> files = const {},
    Map<String, String> aliases = const {},
    this.scriptManifest = const SandboxScriptManifest.empty(),
  }) : files = _copyFiles(files),
       aliases = Map.unmodifiable(aliases) {
    if (aliases.length > 64) {
      throw const SandboxException(SandboxIssue.inputTooLarge);
    }
    var totalBytes = scriptManifest.byteLength;
    for (final bytes in this.files.values) {
      totalBytes += bytes.length;
    }
    if (totalBytes > compatibilityMaxTotalAssetBytes) {
      throw const SandboxException(SandboxIssue.inputTooLarge);
    }
    if (aliases.entries.any(
      (entry) =>
          !isCompatibilityAlias(entry.key) ||
          !this.files.containsKey(entry.value) ||
          scriptManifest.aliases.contains(entry.key),
    )) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
  }

  final Map<String, Uint8List> files;
  final Map<String, String> aliases;
  final SandboxScriptManifest scriptManifest;

  /// 用于 start 消息；静态模式与旧调用格式相同，绝不传输脚本字节。
  Map<String, Object> toStartArguments({required bool scriptsEnabled}) => {
    'files': files,
    'aliases': aliases,
    if (scriptsEnabled && scriptManifest.entries.isNotEmpty)
      'scriptAssets': scriptManifest.toPlatform(),
  };

  /// 脚本解析独立于静态资源和诊断的旧接口，默认关闭。
  SandboxScriptAsset? resolveScript(
    String url, {
    bool scriptsEnabled = false,
  }) => scriptsEnabled ? scriptManifest.find(url) : null;

  /// 只解析精确登记的虚拟地址或别名，不归一化百分号、点段或查询串。
  String? resolve(String url) {
    if (url.length > 512) {
      return null;
    }
    final alias = aliases[url];
    if (alias != null) {
      return alias;
    }
    const prefix = '$compatibilityAssetOrigin/assets/';
    if (!url.startsWith(prefix)) {
      return null;
    }
    final path = url.substring(prefix.length);
    return files.containsKey(path) ? path : null;
  }

  static Map<String, Uint8List> _copyFiles(Map<String, Uint8List> files) {
    if (files.length > 256) {
      throw const SandboxException(SandboxIssue.inputTooLarge);
    }
    var total = 0;
    for (final entry in files.entries) {
      if (!isCompatibilityAssetPath(entry.key)) {
        throw const SandboxException(SandboxIssue.invalidInput);
      }
      total += entry.value.length;
      if (entry.value.length > compatibilityMaxAssetBytes ||
          total > compatibilityMaxTotalAssetBytes) {
        throw const SandboxException(SandboxIssue.inputTooLarge);
      }
    }
    return Map.unmodifiable(
      files.map((key, value) => MapEntry(key, value.asUnmodifiableView())),
    );
  }

  @override
  String toString() => 'SandboxAssets(<redacted>)';
}
