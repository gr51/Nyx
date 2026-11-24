// 声明插件包校验、显式授权确认、版本比较交换与卸载的窄仓库接口。
import '../models/plugin_capability.dart';
import '../models/plugin_package.dart';

abstract interface class PluginPackageRepository {
  Future<List<PluginInstallation>> listInstalled();
  Future<PluginInstallPreview> preview(List<int> archiveBytes);
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  });
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest);
  Future<List<int>> readFile(String id, String digest, String relativePath);
  Future<void> remove(String id, {required String expectedDigest});
}
