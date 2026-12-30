// 描述随应用分发的真实脚本包工件；目录只提供安装来源，不含原生执行入口或安装状态。
import 'plugin_manifest.dart';
import 'plugin_package.dart';

final class BundledPluginEntry {
  BundledPluginEntry({
    required this.manifest,
    required this.digest,
    required this.assetPath,
    required this.summary,
    this.defaultEnabled = true,
    Iterable<String> previousDigests = const [],
    Iterable<String> legacyStateDigests = const [],
  }) : previousDigests = Set.unmodifiable(previousDigests),
       legacyStateDigests = Set.unmodifiable(legacyStateDigests) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        [...this.previousDigests, ...this.legacyStateDigests].any(
          (value) =>
              !RegExp(r'^[a-f0-9]{64}$').hasMatch(value) || value == digest,
        ) ||
        !assetPath.startsWith('assets/plugins/bundled/') ||
        !assetPath.endsWith('.tpg') ||
        assetPath.contains('..') ||
        summary.trim().isEmpty) {
      throw const PluginPackageException('bundled_catalog', '预装插件工件目录无效');
    }
  }

  final PluginManifest manifest;
  final String digest;
  final String assetPath;
  final String summary;
  final bool defaultEnabled;

  /// 可由当前预装工件升级的可信旧包摘要。
  final Set<String> previousDigests;

  /// 旧原生入口使用的私有状态摘要，仅用于同插件的状态迁移。
  final Set<String> legacyStateDigests;
  String get id => manifest.id;
}

/// 应用分发来源与安装目录分离；卸载、升级和运行只认可实际发布的安装版本。
final class BundledPluginCatalog {
  BundledPluginCatalog({Iterable<BundledPluginEntry> entries = const []})
    : entries = List.unmodifiable(entries) {
    for (final entry in this.entries) {
      if (_byId.containsKey(entry.id)) {
        throw const PluginPackageException('bundled_catalog', '预装插件工件 ID 重复');
      }
      _byId[entry.id] = entry;
    }
  }

  final List<BundledPluginEntry> entries;
  final _byId = <String, BundledPluginEntry>{};
  BundledPluginEntry? byId(String id) => _byId[id];
  Set<String> defaultEnabledIds() => {
    for (final entry in entries)
      if (entry.defaultEnabled) entry.id,
  };
}
