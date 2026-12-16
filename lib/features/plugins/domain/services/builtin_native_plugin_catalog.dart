// 保存应用注入的原生插件清单、发布标识与启动入口，不引用任何具体插件实现。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/plugin_abi_v2.dart';
import '../models/plugin_package.dart';
import 'nyx_plugin_sdk.dart';

final class BuiltinNativePluginEntry {
  BuiltinNativePluginEntry({
    required this.manifest,
    required this.entrypoint,
    required this.summary,
    required this.replacesStWorkflow,
    this.defaultEnabled = true,
    this.cardSurface,
    Set<String> cardProtocols = const {},
  }) : cardProtocols = Set.unmodifiable(cardProtocols),
       release = NyxPluginRelease(
         manifest: manifest,
         digest: sha256
             .convert(utf8.encode('nyx:${manifest.id}:${manifest.version}'))
             .toString(),
       ) {
    validate();
  }

  String get id => manifest.id;
  final PluginManifestV2 manifest;
  final NyxPluginRelease release;
  final NyxPluginEntrypoint entrypoint;
  final String summary;
  final String replacesStWorkflow;
  final bool defaultEnabled;

  /// 应用装配层提供的展示引用；领域目录不构造或调用展示对象。
  final Object? cardSurface;
  final Set<String> cardProtocols;

  /// 随应用提供的插件仍使用统一安装身份；原生入口由此目录作为来源适配器解析。
  PluginInstallationRecord get installation => PluginInstallationRecord(
    id: manifest.id,
    name: manifest.name,
    version: manifest.version,
    digest: release.digest,
    source: PluginSource.appProvided,
    installedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    capabilityIds: manifest.contributions.permissions,
  );

  void validate() {
    manifest.validate();
    for (final (value, limit) in [(summary, 240), (replacesStWorkflow, 160)]) {
      if (value.trim().isEmpty ||
          value != value.trim() ||
          value.length > limit ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
        throw const PluginPackageException('builtin_catalog', '随应用提供的插件摘要无效');
      }
    }
  }
}

/// 目录只管理显式注入的条目；空目录也是有效的无插件宿主配置。
final class BuiltinNativePluginCatalog {
  BuiltinNativePluginCatalog({
    Iterable<BuiltinNativePluginEntry> entries = const [],
  }) : entries = List.unmodifiable(entries) {
    for (final entry in this.entries) {
      entry.validate();
      if (_byId.containsKey(entry.id)) {
        throw PluginPackageException(
          'builtin_catalog',
          '随应用提供的插件 ID 重复：${entry.id}',
        );
      }
      _byId[entry.id] = entry;
    }
  }

  final List<BuiltinNativePluginEntry> entries;
  final _byId = <String, BuiltinNativePluginEntry>{};

  BuiltinNativePluginEntry? byId(String id) => _byId[id];

  Set<String> defaultEnabledIds() => {
    for (final entry in entries)
      if (entry.defaultEnabled) entry.id,
  };

  BuiltinNativePluginEntry? cardSurfaceFor(String protocol) {
    for (final entry in entries) {
      if (entry.cardSurface != null && entry.cardProtocols.contains(protocol)) {
        return entry;
      }
    }
    return null;
  }

  List<NyxPluginRelease> buildReleases() =>
      List.unmodifiable(entries.map((entry) => entry.release));

  Future<void> startPlugin(
    NyxPluginRelease release,
    NyxPluginHostContext host,
  ) async {
    final entry = byId(release.manifest.id);
    if (entry == null ||
        release.digest != entry.release.digest ||
        jsonEncode(release.manifest.toJson()) !=
            jsonEncode(entry.manifest.toJson())) {
      throw const PluginPackageException('builtin_catalog', '随应用提供的插件发布标识不匹配');
    }
    await entry.entrypoint(release, host);
  }
}
