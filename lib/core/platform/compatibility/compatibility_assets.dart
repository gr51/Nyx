// 校验内存静态资产和显式 HTTPS 别名，未命中或任何文件地址默认拒绝。
import 'dart:typed_data';

import 'compatibility_failure.dart';

const compatibilityAssetOrigin = 'https://nyx-compat-assets.invalid';
const compatibilityMaxAssetBytes = 512 * 1024;
const compatibilityMaxTotalAssetBytes = 4 * 1024 * 1024;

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
  'woff': 'font/woff',
  'woff2': 'font/woff2',
};

bool isCompatibilityAssetPath(String path) =>
    path.length <= 240 &&
    _assetPath.hasMatch(path) &&
    compatibilityAssetMimeTypes.containsKey(path.split('.').last);

bool isCompatibilityAlias(String url) {
  if (url.length > 512 ||
      !RegExp(r'^https://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*$')
          .hasMatch(url) ||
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
      !url.startsWith('$compatibilityAssetOrigin/');
}

class CompatibilityAssets {
  CompatibilityAssets({
    Map<String, Uint8List> files = const {},
    Map<String, String> aliases = const {},
  }) : files = _copyFiles(files), aliases = Map.unmodifiable(aliases) {
    if (aliases.length > 64) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    if (aliases.entries.any(
      (entry) =>
          !isCompatibilityAlias(entry.key) || !this.files.containsKey(entry.value),
    )) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
  }

  final Map<String, Uint8List> files;
  final Map<String, String> aliases;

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
    if (files.length > 64) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    var total = 0;
    for (final entry in files.entries) {
      if (!isCompatibilityAssetPath(entry.key)) {
        throw const CompatibilityException(CompatibilityIssue.invalidInput);
      }
      total += entry.value.length;
      if (entry.value.length > compatibilityMaxAssetBytes ||
          total > compatibilityMaxTotalAssetBytes) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
    }
    return Map.unmodifiable(files.map(
      (key, value) =>
          MapEntry(key, Uint8List.fromList(value).asUnmodifiableView()),
    ));
  }

  @override
  String toString() => 'CompatibilityAssets(<redacted>)';
}
