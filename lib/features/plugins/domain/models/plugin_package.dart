// 定义安装预览、已发布插件版本与可恢复的安全导入错误。
import 'plugin_capability.dart';
import 'plugin_manifest.dart';

enum PluginSource {
  appProvided('app_provided', '随应用提供'),
  externalPackage('external_package', '外部安装包');

  const PluginSource(this.id, this.label);

  final String id;
  final String label;

  static PluginSource? tryParse(String value) {
    for (final source in values) {
      if (source.id == value) return source;
    }
    return null;
  }
}

/// 统一描述插件安装身份；执行入口由来源适配器解析，不由安装记录持有。
final class PluginRegistryEntry {
  const PluginRegistryEntry({
    required this.record,
    required this.installed,
    required this.enabled,
    this.summary,
    this.installation,
  });

  final PluginInstallationRecord record;
  final bool installed;
  final bool enabled;
  final String? summary;
  final PluginInstallation? installation;

  bool get isAppProvided => record.source == PluginSource.appProvided;
}

final class PluginInstallationRecord {
  PluginInstallationRecord({
    required this.id,
    required this.name,
    required this.version,
    required this.digest,
    required this.source,
    this.installedAt,
    required Iterable<String> capabilityIds,
  }) : capabilityIds = Set.unmodifiable(capabilityIds);

  final String id;
  final String name;
  final String version;
  final String digest;
  final PluginSource source;
  final DateTime? installedAt;
  final Set<String> capabilityIds;
}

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
    this.source = PluginSource.externalPackage,
  }) : grantedCapabilities = Set.unmodifiable(grantedCapabilities);
  final PluginManifest manifest;
  final String digest;
  final DateTime installedAt;
  final Set<PluginCapability> grantedCapabilities;
  final PluginSource source;

  PluginInstallationRecord get record => PluginInstallationRecord(
    id: manifest.id,
    name: manifest.name,
    version: manifest.version,
    digest: digest,
    source: source,
    installedAt: installedAt,
    capabilityIds: grantedCapabilities.map((capability) => capability.id),
  );
}

final class PluginPackageException implements Exception {
  const PluginPackageException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}
