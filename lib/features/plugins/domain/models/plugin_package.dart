// 定义安装预览、已发布插件版本与可恢复的安全导入错误。
import 'plugin_capability.dart';
import 'plugin_manifest.dart';

final class PluginInstallPreview {
  const PluginInstallPreview({
    required this.manifest,
    required this.digest,
    required this.fileCount,
    required this.uncompressedBytes,
    this.previousDigest,
  });
  final PluginManifest manifest;
  final String digest;
  final int fileCount;
  final int uncompressedBytes;
  final String? previousDigest;
}

final class PluginInstallation {
  PluginInstallation({
    required this.manifest,
    required this.digest,
    required this.installedAt,
    required Iterable<PluginCapability> grantedCapabilities,
  }) : grantedCapabilities = Set.unmodifiable(grantedCapabilities);
  final PluginManifest manifest;
  final String digest;
  final DateTime installedAt;
  final Set<PluginCapability> grantedCapabilities;
}

final class PluginPackageException implements Exception {
  const PluginPackageException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}
