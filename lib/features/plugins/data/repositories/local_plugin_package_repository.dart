// 协调无执行的插件包预览、显式授权及私有仓库发布，预览令牌仅在本仓库有效。
import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../services/plugin_archive_validator.dart';
import '../services/plugin_package_storage.dart';

/// 工坊升级需要单独确认，普通安装接口仍不覆盖现有插件。
abstract interface class PluginPackageUpgrader {
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
  });
}

final class LocalPluginPackageRepository
    implements
        PluginPackageRepository,
        PluginPackageUpgrader,
        PluginPackageVersionReader {
  LocalPluginPackageRepository({
    PluginPackageStorage? storage,
    this._validator = const PluginArchiveValidator(),
  }) : _storage = storage ?? PluginPackageStorage();
  final PluginPackageStorage _storage;
  final PluginArchiveValidator _validator;
  final _pending = <PluginInstallPreview, ValidatedPluginPackage>{};

  /// Drops package previews whose expected digest may no longer match disk.
  void invalidatePending() {
    _pending.clear();
  }

  @override
  Future<List<PluginInstallation>> listInstalled() => _storage.listInstalled();

  @override
  Future<PluginInstallPreview> preview(List<int> archiveBytes) async {
    final package = _validator.validate(archiveBytes);
    final matching = (await _storage.listInstalled()).where(
      (item) => item.manifest.id == package.manifest.id,
    );
    final preview = PluginInstallPreview(
      manifest: package.manifest,
      digest: package.digest,
      fileCount: package.files.length,
      uncompressedBytes: package.uncompressedBytes,
      previousDigest: matching.isEmpty ? null : matching.single.digest,
    );
    // 限制未确认预览的内存滞留，只保留本仓库最后一份校验预览。
    _pending.clear();
    _pending[preview] = package;
    return preview;
  }

  @override
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  }) => _confirm(preview, grants, expectedDigest);

  @override
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
  }) async {
    final expected = preview.previousDigest;
    if (expected == null || expected == preview.digest) {
      throw const PluginPackageException('conflict', '没有可升级的已安装版本');
    }
    return _confirm(preview, grants, expected, upgrade: true);
  }

  Future<PluginInstallation> _confirm(
    PluginInstallPreview preview,
    Set<PluginCapability> grants,
    String? expectedDigest, {
    bool upgrade = false,
  }) async {
    final package = _pending.remove(preview);
    if (package == null) {
      throw const PluginPackageException('preview', '安装预览已失效，请重新选择插件包');
    }
    final approved = Set<PluginCapability>.of(grants);
    if (approved.length != package.manifest.capabilities.length ||
        !package.manifest.capabilities.containsAll(approved) ||
        !PluginApi.supportedCapabilitiesForAbi(package.manifest.abiVersion)
            .containsAll(approved)) {
      throw const PluginPackageException('capability', '请明确确认插件所需权限');
    }
    if (expectedDigest != preview.previousDigest) {
      throw const PluginPackageException('conflict', '插件版本已变化，请重新预览');
    }
    return _storage.publish(
      package,
      grants: approved,
      expectedDigest: expectedDigest,
      upgrade: upgrade,
    );
  }

  @override
  Future<PluginInstallation> readInstalledVersion(String id, String digest) =>
      _storage.readInstalledVersion(id, digest);

  @override
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest) =>
      _storage.readRuntimeFiles(id, digest);

  @override
  Future<List<int>> readFile(String id, String digest, String relativePath) =>
      _storage.readFile(id, digest, relativePath);

  @override
  Future<void> remove(String id, {required String expectedDigest}) =>
      _storage.remove(id, expectedDigest);
}
