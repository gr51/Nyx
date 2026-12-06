// 声明统一插件安装仓库及其外部包版本操作接口。
import 'package:flutter/foundation.dart';

import '../models/plugin_capability.dart';
import '../models/plugin_package.dart';
import '../services/builtin_native_plugin_catalog.dart';

abstract interface class PluginInstallationRepository
    extends PluginPackageRepository
    implements PluginPackageUpgrader, PluginPackageVersionReader, Listenable {
  BuiltinNativePluginCatalog get builtinCatalog;
  Set<String> get installedBuiltinIds;
  Set<String> get enabledBuiltinIds;
  List<PluginInstallationRecord> get builtinInstallations;
  Future<List<PluginRegistryEntry>> listRegistryEntries();
  bool isBuiltinInstalled(String id);
  bool isBuiltinEnabled(String id);
  Future<void> load();
  Future<void> setBuiltinInstalled(String id, bool installed);
  Future<void> setBuiltinEnabled(String id, bool enabled);
}

/// 按精确摘要读取已发布且仍被保留的安装记录，不改变工坊当前版列表。
abstract interface class PluginPackageVersionReader {
  Future<PluginInstallation> readInstalledVersion(String id, String digest);
}

abstract interface class PluginPackageUpgrader {
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
  });
}

abstract interface class PluginPackageRepository {
  Future<List<PluginInstallation>> listInstalled();
  Future<PluginInstallPreview> preview(List<int> archiveBytes);

  /// 安装即授予清单声明的全部能力；[grants] 必须与声明集合精确一致。
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  });
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest);
  Future<List<int>> readFile(String id, String digest, String relativePath);
  Future<void> remove(String id, {required String expectedDigest});
}
