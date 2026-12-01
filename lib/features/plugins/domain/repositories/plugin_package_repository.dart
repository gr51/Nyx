// 声明插件包校验、安装确认（声明即授予）、版本比较交换与卸载的窄仓库接口。
import '../models/plugin_capability.dart';
import '../models/plugin_package.dart';

/// 按精确摘要读取已发布且仍被保留的安装记录，不改变工坊当前版列表。
abstract interface class PluginPackageVersionReader {
  Future<PluginInstallation> readInstalledVersion(String id, String digest);
}

abstract interface class PluginPackageRepository {
  Future<List<PluginInstallation>> listInstalled();
  Future<PluginInstallPreview> preview(List<int> archiveBytes);
  /// 安装即授予清单声明的全部能力；[grants] 仅为旧调用方保留，不参与校验。
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  });
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest);
  Future<List<int>> readFile(String id, String digest, String relativePath);
  Future<void> remove(String id, {required String expectedDigest});
}
