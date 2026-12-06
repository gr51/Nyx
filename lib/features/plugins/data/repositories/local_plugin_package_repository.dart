// 协调无执行的插件包预览、显式授权及私有仓库发布，预览令牌仅在本仓库有效。
import 'package:flutter/foundation.dart';

import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../../domain/services/builtin_native_plugin_catalog.dart';
import '../services/plugin_archive_validator.dart';
import '../services/plugin_package_storage.dart';
import 'builtin_plugin_preferences.dart';

final class PluginInstallationRepositoryAdapter extends ChangeNotifier
    implements
        PluginInstallationRepository,
        PluginPackageUpgrader,
        PluginPackageVersionReader {
  PluginInstallationRepositoryAdapter(
    this._delegate, {
    BuiltinNativePluginCatalog? builtinCatalog,
  }) : _builtinCatalog = builtinCatalog ?? BuiltinNativePluginCatalog() {
    _installedBuiltinIds = {
      for (final entry in _builtinCatalog.entries) entry.id,
    };
    _enabledBuiltinIds = _builtinCatalog.defaultEnabledIds();
  }

  final PluginPackageRepository _delegate;
  final BuiltinNativePluginCatalog _builtinCatalog;
  late Set<String> _installedBuiltinIds;
  late Set<String> _enabledBuiltinIds;

  @override
  BuiltinNativePluginCatalog get builtinCatalog => _builtinCatalog;
  @override
  Set<String> get installedBuiltinIds => Set.unmodifiable(_installedBuiltinIds);
  @override
  Set<String> get enabledBuiltinIds => Set.unmodifiable(_enabledBuiltinIds);
  @override
  List<PluginInstallationRecord> get builtinInstallations => List.unmodifiable([
    for (final entry in _builtinCatalog.entries)
      if (_installedBuiltinIds.contains(entry.id)) entry.installation,
  ]);
  @override
  bool isBuiltinInstalled(String id) => _installedBuiltinIds.contains(id);
  @override
  bool isBuiltinEnabled(String id) => _enabledBuiltinIds.contains(id);
  @override
  Future<void> load() async {}
  @override
  Future<void> setBuiltinInstalled(String id, bool installed) async {
    if (_builtinCatalog.byId(id) == null) return;
    _installedBuiltinIds = {..._installedBuiltinIds};
    if (installed) {
      _installedBuiltinIds.add(id);
    } else {
      _installedBuiltinIds.remove(id);
      _enabledBuiltinIds = {..._enabledBuiltinIds}..remove(id);
    }
    notifyListeners();
  }

  @override
  Future<void> setBuiltinEnabled(String id, bool enabled) async {
    if (!isBuiltinInstalled(id) || _builtinCatalog.byId(id) == null) return;
    _enabledBuiltinIds = {..._enabledBuiltinIds};
    if (enabled) {
      _enabledBuiltinIds.add(id);
    } else {
      _enabledBuiltinIds.remove(id);
    }
    notifyListeners();
  }

  @override
  Future<List<PluginRegistryEntry>> listRegistryEntries() async {
    final installations = await _delegate.listInstalled();
    return List.unmodifiable([
      for (final installation in installations)
        PluginRegistryEntry(
          record: installation.record,
          installed: true,
          enabled: true,
          installation: installation,
        ),
      for (final entry in _builtinCatalog.entries)
        PluginRegistryEntry(
          record: entry.installation,
          installed: _installedBuiltinIds.contains(entry.id),
          enabled: _enabledBuiltinIds.contains(entry.id),
          summary: entry.summary,
        ),
    ]);
  }

  @override
  Future<List<PluginInstallation>> listInstalled() => _delegate.listInstalled();
  @override
  Future<PluginInstallPreview> preview(List<int> bytes) =>
      _delegate.preview(bytes);
  @override
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  }) => _delegate.confirm(
    preview,
    grants: grants,
    expectedDigest: expectedDigest,
  );
  @override
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest) =>
      _delegate.readRuntimeFiles(id, digest);
  @override
  Future<List<int>> readFile(String id, String digest, String path) =>
      _delegate.readFile(id, digest, path);
  @override
  Future<void> remove(String id, {required String expectedDigest}) =>
      _delegate.remove(id, expectedDigest: expectedDigest);
  @override
  Future<PluginInstallation> readInstalledVersion(String id, String digest) {
    final delegate = _delegate;
    if (delegate case final PluginPackageVersionReader reader) {
      return reader.readInstalledVersion(id, digest);
    }
    throw const PluginPackageException('runtime', '注入的插件仓库不支持按摘要读取插件版本');
  }

  @override
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
  }) {
    final delegate = _delegate;
    if (delegate case final PluginPackageUpgrader upgrader) {
      return upgrader.confirmUpgrade(preview, grants: grants);
    }
    throw const PluginPackageException('upgrade', '注入的插件仓库不支持插件升级');
  }
}

final class LocalPluginPackageRepository extends ChangeNotifier
    implements
        PluginInstallationRepository,
        PluginPackageUpgrader,
        PluginPackageVersionReader {
  LocalPluginPackageRepository({
    PluginPackageStorage? storage,
    this._validator = const PluginArchiveValidator(),
    BuiltinNativePluginCatalog? builtinCatalog,
    LocalBuiltinPluginPreferencesRepository? builtinPreferences,
  }) : _storage = storage ?? PluginPackageStorage(),
       _builtinCatalog = builtinCatalog ?? BuiltinNativePluginCatalog(),
       _builtinPreferences =
           builtinPreferences ??
           const LocalBuiltinPluginPreferencesRepository() {
    _installedBuiltinIds = {
      for (final entry in _builtinCatalog.entries) entry.id,
    };
    _enabledBuiltinIds = _builtinCatalog.defaultEnabledIds();
  }

  final PluginPackageStorage _storage;
  final PluginArchiveValidator _validator;
  final BuiltinNativePluginCatalog _builtinCatalog;
  final LocalBuiltinPluginPreferencesRepository _builtinPreferences;
  final _pending = <PluginInstallPreview, ValidatedPluginPackage>{};
  late Set<String> _installedBuiltinIds;
  late Set<String> _enabledBuiltinIds;
  Map<String, bool> _builtinOverrides = const {};
  bool _disposed = false;

  /// Drops package previews whose expected digest may no longer match disk.
  void invalidatePending() {
    _pending.clear();
  }

  @override
  BuiltinNativePluginCatalog get builtinCatalog => _builtinCatalog;

  @override
  Set<String> get installedBuiltinIds => Set.unmodifiable(_installedBuiltinIds);

  @override
  Set<String> get enabledBuiltinIds => Set.unmodifiable(_enabledBuiltinIds);

  @override
  List<PluginInstallationRecord> get builtinInstallations => List.unmodifiable([
    for (final entry in _builtinCatalog.entries)
      if (_installedBuiltinIds.contains(entry.id)) entry.installation,
  ]);

  @override
  bool isBuiltinInstalled(String id) => _installedBuiltinIds.contains(id);

  @override
  bool isBuiltinEnabled(String id) => _enabledBuiltinIds.contains(id);

  @override
  Future<void> load() async {
    final results = await Future.wait<Object?>([
      _builtinPreferences.loadOverrides(),
      _builtinPreferences.loadInstalled(),
    ]);
    if (_disposed) return;
    _builtinOverrides = Map.unmodifiable(results[0] as Map<String, bool>);
    final saved = results[1] as Set<String>?;
    _installedBuiltinIds = saved == null
        ? {for (final entry in _builtinCatalog.entries) entry.id}
        : {
            for (final entry in _builtinCatalog.entries)
              if (saved.contains(entry.id)) entry.id,
          };
    _recomputeBuiltinEnabled();
    notifyListeners();
  }

  @override
  Future<void> setBuiltinInstalled(String id, bool installed) async {
    if (_disposed || _builtinCatalog.byId(id) == null) return;
    final previousInstalled = _installedBuiltinIds;
    final previousEnabled = _enabledBuiltinIds;
    final previousOverrides = _builtinOverrides;
    _installedBuiltinIds = {...previousInstalled};
    if (installed) {
      _installedBuiltinIds.add(id);
    } else {
      _installedBuiltinIds.remove(id);
      _enabledBuiltinIds = {..._enabledBuiltinIds}..remove(id);
    }
    // 先发布运行状态，让当前会话立即撤销旧注册和租约。
    notifyListeners();
    try {
      await _builtinPreferences.saveInstalled(_installedBuiltinIds);
      if (!installed) {
        await _builtinPreferences.saveOverrides(_builtinOverrides);
      }
    } catch (_) {
      _installedBuiltinIds = previousInstalled;
      _enabledBuiltinIds = previousEnabled;
      _builtinOverrides = previousOverrides;
      notifyListeners();
      rethrow;
    }
  }

  @override
  Future<void> setBuiltinEnabled(String id, bool enabled) async {
    final entry = _builtinCatalog.byId(id);
    if (_disposed || entry == null || !isBuiltinInstalled(id)) return;
    final previousOverrides = _builtinOverrides;
    final previousEnabled = _enabledBuiltinIds;
    final next = Map<String, bool>.of(_builtinOverrides);
    if (enabled == entry.defaultEnabled) {
      next.remove(id);
    } else {
      next[id] = enabled;
    }
    _builtinOverrides = Map.unmodifiable(next);
    _recomputeBuiltinEnabled();
    // 先发布运行状态，让当前会话立即撤销或重建插件运行实例。
    notifyListeners();
    try {
      await _builtinPreferences.saveOverrides(_builtinOverrides);
    } catch (_) {
      _builtinOverrides = previousOverrides;
      _enabledBuiltinIds = previousEnabled;
      notifyListeners();
      rethrow;
    }
  }

  void _recomputeBuiltinEnabled() {
    _enabledBuiltinIds = {
      for (final entry in _builtinCatalog.entries)
        if (_installedBuiltinIds.contains(entry.id) &&
            (_builtinOverrides[entry.id] ?? entry.defaultEnabled))
          entry.id,
    };
  }

  @override
  Future<List<PluginRegistryEntry>> listRegistryEntries() async {
    final external = await _storage.listInstalled();
    return List.unmodifiable([
      for (final installation in external)
        PluginRegistryEntry(
          record: installation.record,
          installed: true,
          enabled: true,
          installation: installation,
        ),
      for (final entry in _builtinCatalog.entries)
        PluginRegistryEntry(
          record: entry.installation,
          installed: _installedBuiltinIds.contains(entry.id),
          enabled: _enabledBuiltinIds.contains(entry.id),
          summary: entry.summary,
        ),
    ]);
  }

  @override
  Future<List<PluginInstallation>> listInstalled() async {
    final external = await _storage.listInstalled();
    return List.unmodifiable(external);
  }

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
    // 确认时提交的授权必须与清单声明精确一致，失败同样消费预览。
    final declared = preview.manifest.capabilities;
    if (grants.length != declared.length || !grants.containsAll(declared)) {
      throw const PluginPackageException('capability', '插件授权与清单声明不一致');
    }
    if (expectedDigest != preview.previousDigest) {
      throw const PluginPackageException('conflict', '插件版本已变化，请重新预览');
    }
    return _storage.publish(
      package,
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

  @override
  void dispose() {
    _disposed = true;
    _pending.clear();
    super.dispose();
  }
}
