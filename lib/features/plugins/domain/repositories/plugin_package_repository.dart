// 声明统一插件包安装、版本读取及提交点租约校验契约。
import '../models/bundled_plugin_catalog.dart';
import '../models/plugin_capability.dart';
import '../models/plugin_package.dart';

abstract interface class PluginInstallationRepository
    extends PluginPackageRepository {
  /// 安装提交后同步通知；领域契约不依赖 Flutter 通知类型。
  void addListener(void Function() listener);
  void removeListener(void Function() listener);

  BundledPluginCatalog get bundledCatalog;

  /// 当前版和仍保留的精确授权版在同一次发布中更新。
  Map<String, Map<String, PluginInstallation>> get retainedInstallations;

  /// 同步快照只包含真正发布的当前版本；来源元数据不参与运行入口选择。
  List<PluginInstallation> get installedSnapshot;
  List<PluginInstallation> get enabledInstallations;

  /// 保留工坊旧名称，内容投影自实际安装而不是独立安装标记。
  Set<String> get installedBuiltinIds;
  Set<String> get enabledBuiltinIds;
  List<PluginInstallationRecord> get builtinInstallations;
  Future<List<PluginRegistryEntry>> listRegistryEntries();
  bool isBuiltinInstalled(String id);
  bool isBuiltinEnabled(String id);
  Future<void> load();
  Future<PluginInstallPreview> previewBundled(String id);
  Future<bool> setBuiltinInstalled(
    String id,
    bool installed, {
    bool Function()? isCurrent,
  });
  Future<void> setBuiltinEnabled(String id, bool enabled);
}

/// 按精确摘要读取已发布且仍被会话引用的安装记录。
abstract interface class PluginPackageVersionReader {
  Future<PluginInstallation> readInstalledVersion(String id, String digest);
}

abstract interface class PluginPackageUpgrader {
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    bool Function()? isCurrent,
  });
}

/// 每个仓库都提供完整包操作；租约由真正写入 owner 在提交点同步复核。
abstract interface class PluginPackageRepository
    implements PluginPackageUpgrader, PluginPackageVersionReader {
  Object get packageWriteIdentity;
  Future<List<PluginInstallation>> listInstalled();
  Future<PluginInstallPreview> preview(List<int> archiveBytes);

  /// 安装即授予清单声明的全部能力；[grants] 必须与声明集合精确一致。
  /// [reinstall] 重新发布同摘要的已验证文件，而不是直接返回旧记录。
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
    bool reinstall = false,
    bool Function()? isCurrent,
  });
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest);
  Future<List<int>> readFile(String id, String digest, String relativePath);
  Future<void> remove(
    String id, {
    required String expectedDigest,
    bool Function()? isCurrent,
  });
}
