// 将预装和外部脚本包统一交给真实版本存储，并在提交后发布安装与启用快照。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/models/bundled_plugin_catalog.dart';
import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../services/plugin_archive_validator.dart';
import '../services/plugin_bundled_bootstrap.dart';
import '../services/plugin_manifest_codec.dart';
import '../services/plugin_package_storage.dart';
import 'builtin_plugin_preferences.dart';

final class LocalPluginPackageRepository extends ChangeNotifier
    implements PluginInstallationRepository {
  LocalPluginPackageRepository({
    PluginPackageStorage? storage,
    this._validator = const PluginArchiveValidator(),
    BundledPluginCatalog? bundledCatalog,
    LocalBuiltinPluginPreferencesRepository? builtinPreferences,
    Future<List<int>> Function(String assetPath)? readBundledAsset,
    Set<String> legacyBundledIds = const {},
  }) : _storage = storage ?? PluginPackageStorage(),
       _bundledCatalog = bundledCatalog ?? BundledPluginCatalog(),
       _readBundledAsset = readBundledAsset ?? _loadAsset {
    _preferences =
        builtinPreferences ??
        LocalBuiltinPluginPreferencesRepository(
          rootDirectory: _storage.stateDirectory,
        );
    _bootstrap = PluginBundledBootstrap(
      stateDirectory: _storage.stateDirectory,
      legacyDirectory: () => _preferences.legacyDirectory,
      legacyBundledIds: legacyBundledIds,
    );
  }

  final PluginPackageStorage _storage;
  final PluginArchiveValidator _validator;
  final BundledPluginCatalog _bundledCatalog;
  final Future<List<int>> Function(String assetPath) _readBundledAsset;
  late final LocalBuiltinPluginPreferencesRepository _preferences;
  late final PluginBundledBootstrap _bootstrap;
  final _pending = <PluginInstallPreview, ValidatedPluginPackage>{};
  final _pendingSources = <PluginInstallPreview, PluginSource>{};
  final _runtimeFilesCache = <String, Map<String, List<int>>>{};
  List<PluginInstallation> _installed = const [];
  Map<String, Map<String, PluginInstallation>> _retained = const {};
  Map<String, bool> _overrides = const {};
  bool _initialized = false;
  bool _disposed = false;

  @override
  Object get packageWriteIdentity => _storage;

  @override
  BundledPluginCatalog get bundledCatalog => _bundledCatalog;

  @override
  List<PluginInstallation> get installedSnapshot => _installed;

  @override
  Map<String, Map<String, PluginInstallation>> get retainedInstallations =>
      _retained;

  @override
  List<PluginInstallation> get enabledInstallations => List.unmodifiable(
    _installed.where((installation) => _enabled(installation.manifest.id)),
  );

  @override
  Set<String> get installedBuiltinIds => Set.unmodifiable({
    for (final installation in _installed)
      if (_bundledCatalog.byId(installation.manifest.id) != null)
        installation.manifest.id,
  });

  @override
  Set<String> get enabledBuiltinIds => Set.unmodifiable({
    for (final installation in enabledInstallations)
      if (_bundledCatalog.byId(installation.manifest.id) != null)
        installation.manifest.id,
  });

  @override
  List<PluginInstallationRecord> get builtinInstallations => List.unmodifiable([
    for (final installation in _installed)
      if (_bundledCatalog.byId(installation.manifest.id) != null)
        _record(installation),
  ]);

  @override
  bool isBuiltinInstalled(String id) => installedBuiltinIds.contains(id);

  @override
  bool isBuiltinEnabled(String id) => enabledBuiltinIds.contains(id);

  bool _enabled(String id) =>
      _overrides[id] ?? _bundledCatalog.byId(id)?.defaultEnabled ?? true;

  void invalidatePending() {
    _pending.clear();
    _pendingSources.clear();
  }

  Future<T> _operation<T>(
    Future<T> Function() operation, {
    bool Function()? isCurrent,
    bool refresh = true,
  }) => _bootstrap.serialized((state) async {
    bool current() => !_disposed && (isCurrent?.call() ?? true);
    _check(current);
    if (!_initialized) {
      await _initialize(state, current);
    } else if (refresh) {
      // 同目录的另一个仓库可能已提交；一次读取当前版与保留版后再同步通知。
      await _refreshSnapshot(current);
    }
    _check(current);
    return operation();
  });

  Future<void> _initialize(Directory state, bool Function() current) async {
    if (_initialized) return;
    final overrides = Map<String, bool>.of(
      await _preferences.loadOverrides(isCurrent: current),
    );
    var overridesChanged = false;
    final processed = await _bootstrap.readProcessed(state, isCurrent: current);
    final initialSnapshot = await _storage.readInstallationSnapshot();
    var installed = initialSnapshot.installed;
    var publishedAny = false;
    var changed = false;
    if (_bundledCatalog.entries.isNotEmpty) {
      final activeBundledIds = {
        for (final entry in _bundledCatalog.entries) entry.id,
      };
      // 自动清理已从随包目录退役的旧预装插件，不影响外部安装的插件包。
      for (final existing in installed.toList()) {
        if (existing.source == PluginSource.appProvided &&
            !activeBundledIds.contains(existing.manifest.id)) {
          _check(current);
          await _storage.remove(
            existing.manifest.id,
            existing.digest,
            isCurrent: current,
          );
          _runtimeFilesCache.remove(
            '${existing.manifest.id}:${existing.digest}',
          );
          if (overrides.remove(existing.manifest.id) != null) {
            overridesChanged = true;
          }
          installed = [
            for (final item in installed)
              if (item.manifest.id != existing.manifest.id) item,
          ];
          publishedAny = true;
        }
      }
    }
    for (final entry in _bundledCatalog.entries) {
      _check(current);
      final existing = installed
          .where((item) => item.manifest.id == entry.id)
          .firstOrNull;
      if (existing == null) {
        if (processed.contains(entry.id)) continue;
        final installation = await _storage.publish(
          await _bundledPackage(entry),
          source: PluginSource.appProvided,
          isCurrent: current,
        );
        installed = [...installed, installation];
        publishedAny = true;
      } else if (existing.source == PluginSource.appProvided &&
          entry.previousDigests.contains(existing.digest)) {
        final installation = await _storage.publish(
          await _bundledPackage(entry),
          expectedDigest: existing.digest,
          upgrade: true,
          source: PluginSource.appProvided,
          isCurrent: current,
        );
        installed = [
          for (final item in installed)
            if (item.manifest.id == entry.id) installation else item,
        ];
        publishedAny = true;
      }
      if (processed.add(entry.id)) changed = true;
    }
    if (overridesChanged) {
      await _preferences.saveOverrides(overrides, isCurrent: current);
    }
    if (changed) {
      await _bootstrap.writeProcessed(state, processed, isCurrent: current);
    }
    await _refreshSnapshot(
      current,
      overrides: overrides,
      snapshot: publishedAny ? null : initialSnapshot,
    );
    _initialized = true;
  }

  @override
  Future<void> load() => _bootstrap.serialized((state) async {
    _check(() => !_disposed);
    _initialized = false;
    await _initialize(state, () => !_disposed);
  });

  @override
  Future<List<PluginInstallation>> listInstalled() => _initialized
      ? Future<List<PluginInstallation>>.value(_installed)
      : _operation(() async => _installed);

  @override
  Future<List<PluginRegistryEntry>> listRegistryEntries() async {
    final installed = _initialized ? _installed : await listInstalled();
    final ids = {for (final item in installed) item.manifest.id};
    final entries = [
      for (final installation in installed)
        PluginRegistryEntry(
          record: _record(installation),
          installed: true,
          enabled: _enabled(installation.manifest.id),
          summary: _bundledCatalog.byId(installation.manifest.id)?.summary,
          installation: installation,
        ),
      for (final entry in _bundledCatalog.entries)
        if (!ids.contains(entry.id))
          PluginRegistryEntry(
            record: PluginInstallationRecord(
              id: entry.id,
              name: entry.manifest.name,
              version: entry.manifest.version,
              digest: entry.digest,
              source: PluginSource.appProvided,
              capabilityIds: entry.manifest.capabilities.map((item) => item.id),
            ),
            installed: false,
            enabled: false,
            summary: entry.summary,
          ),
    ];
    entries.sort(
      (a, b) => _comparePluginOrder(
        a.record.id,
        a.record.name,
        b.record.id,
        b.record.name,
      ),
    );
    return List.unmodifiable(entries);
  }

  int _catalogIndex(String id) {
    final entries = _bundledCatalog.entries;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].id == id) return i;
    }
    return entries.length;
  }

  int _comparePluginOrder(
    String idA,
    String nameA,
    String idB,
    String nameB,
  ) {
    final indexA = _catalogIndex(idA);
    final indexB = _catalogIndex(idB);
    if (indexA != indexB) return indexA.compareTo(indexB);
    return nameA.compareTo(nameB);
  }

  PluginInstallationRecord _record(PluginInstallation installation) =>
      installation.record;

  @override
  Future<PluginInstallPreview> preview(List<int> archiveBytes) =>
      _operation(() async => _preview(_validator.validate(archiveBytes)));

  @override
  Future<PluginInstallPreview> previewBundled(String id) =>
      _operation(() async {
        final entry = _bundledCatalog.byId(id);
        if (entry == null) {
          throw const PluginPackageException('not_found', '没有此插件的随包工件');
        }
        return _preview(
          await _bundledPackage(entry),
          source: PluginSource.appProvided,
        );
      });

  Future<ValidatedPluginPackage> _bundledPackage(
    BundledPluginEntry entry,
  ) async {
    try {
      final package = _validator.validate(
        await _readBundledAsset(entry.assetPath),
      );
      final actualManifest = PluginManifestCodec.encode(package.manifest)
        ..['capabilities'] =
            (package.manifest.capabilities
                .map((capability) => capability.id)
                .toList()
              ..sort());
      final expectedManifest = PluginManifestCodec.encode(entry.manifest)
        ..['capabilities'] =
            (entry.manifest.capabilities
                .map((capability) => capability.id)
                .toList()
              ..sort());
      if (package.digest != entry.digest ||
          package.manifest.id != entry.id ||
          package.manifest.version != entry.manifest.version ||
          !_sameJson(actualManifest, expectedManifest)) {
        throw const PluginPackageException('integrity', '预装工件与目录身份不匹配');
      }
      return package;
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      throw const PluginPackageException('bundled_asset', '无法读取预装插件工件，请重试');
    }
  }

  Future<PluginInstallPreview> _preview(
    ValidatedPluginPackage package, {
    PluginSource source = PluginSource.externalPackage,
  }) async {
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
    invalidatePending();
    _pending[preview] = package;
    _pendingSources[preview] = source;
    return preview;
  }

  @override
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
    bool reinstall = false,
    bool Function()? isCurrent,
  }) => _confirm(
    preview,
    grants,
    expectedDigest,
    reinstall: reinstall,
    isCurrent: isCurrent,
  );

  @override
  Future<PluginInstallation> confirmUpgrade(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    bool Function()? isCurrent,
  }) async {
    final expected = preview.previousDigest;
    if (expected == null || expected == preview.digest) {
      throw const PluginPackageException('conflict', '没有可升级的已安装版本');
    }
    return _confirm(
      preview,
      grants,
      expected,
      upgrade: true,
      isCurrent: isCurrent,
    );
  }

  Future<PluginInstallation> _confirm(
    PluginInstallPreview preview,
    Set<PluginCapability> grants,
    String? expectedDigest, {
    bool upgrade = false,
    bool reinstall = false,
    bool Function()? isCurrent,
  }) => _operation(() async {
    final package = _pending.remove(preview);
    final source = _pendingSources.remove(preview);
    if (package == null || source == null) {
      throw const PluginPackageException('preview', '安装预览已失效，请重新选择插件包');
    }
    final declared = package.manifest.capabilities;
    if (grants.length != declared.length || !grants.containsAll(declared)) {
      throw const PluginPackageException('capability', '插件授权与清单声明不一致');
    }
    if (expectedDigest != preview.previousDigest) {
      throw const PluginPackageException('conflict', '插件版本已变化，请重新预览');
    }
    final installation = await _storage.publish(
      package,
      expectedDigest: expectedDigest,
      upgrade: upgrade,
      reinstall: reinstall,
      source: source,
      isCurrent: () => !_disposed && (isCurrent?.call() ?? true),
    );
    await _acceptInstallation();
    return installation;
  }, isCurrent: isCurrent);

  @override
  Future<bool> setBuiltinInstalled(
    String id,
    bool installed, {
    bool Function()? isCurrent,
  }) => _operation(() async {
    final entry = _bundledCatalog.byId(id);
    if (entry == null) return false;
    final current = (await _storage.listInstalled())
        .where((item) => item.manifest.id == id)
        .firstOrNull;
    if ((current != null) == installed) return false;
    if (!installed) {
      await _remove(id, current!.digest, isCurrent: isCurrent);
    } else {
      await _storage.publish(
        await _bundledPackage(entry),
        source: PluginSource.appProvided,
        isCurrent: () => !_disposed && (isCurrent?.call() ?? true),
      );
      await _acceptInstallation();
    }
    return true;
  }, isCurrent: isCurrent);

  @override
  Future<void> setBuiltinEnabled(String id, bool enabled) =>
      _operation(() async {
        if (!_installed.any((item) => item.manifest.id == id)) return;
        final next = Map<String, bool>.of(_overrides);
        if (enabled == (_bundledCatalog.byId(id)?.defaultEnabled ?? true)) {
          next.remove(id);
        } else {
          next[id] = enabled;
        }
        await _preferences.saveOverrides(next, isCurrent: () => !_disposed);
        _overrides = Map.unmodifiable(next);
        if (!_disposed) notifyListeners();
      });

  @override
  Future<PluginInstallation> readInstalledVersion(String id, String digest) {
    if (_initialized) {
      for (final item in _installed) {
        if (item.manifest.id == id && item.digest == digest) {
          return Future<PluginInstallation>.value(item);
        }
      }
      final retained = _retained[id]?[digest];
      if (retained != null) {
        return Future<PluginInstallation>.value(retained);
      }
    }
    return _operation(
      () => _storage.readInstalledVersion(id, digest),
      refresh: false,
    );
  }

  @override
  Future<Map<String, List<int>>> readRuntimeFiles(
    String id,
    String digest,
  ) async {
    final key = '$id:$digest';
    final cached = _runtimeFilesCache[key];
    if (cached != null) return cached;
    final files = await _operation(
      () => _storage.readRuntimeFiles(id, digest),
      refresh: false,
    );
    _runtimeFilesCache[key] = files;
    return files;
  }

  @override
  Future<List<int>> readFile(String id, String digest, String relativePath) {
    final cached = _runtimeFilesCache['$id:$digest']?[relativePath];
    if (cached != null) return Future<List<int>>.value(cached);
    return _operation(
      () => _storage.readFile(id, digest, relativePath),
      refresh: false,
    );
  }

  @override
  Future<void> remove(
    String id, {
    required String expectedDigest,
    bool Function()? isCurrent,
  }) => _operation(
    () => _remove(id, expectedDigest, isCurrent: isCurrent),
    isCurrent: isCurrent,
  );

  Future<void> _remove(
    String id,
    String expectedDigest, {
    bool Function()? isCurrent,
  }) async {
    await _storage.remove(
      id,
      expectedDigest,
      isCurrent: () => !_disposed && (isCurrent?.call() ?? true),
    );
    _runtimeFilesCache.remove('$id:$expectedDigest');
    await _acceptInstallation();
  }

  Future<void> _acceptInstallation() async {
    if (_disposed) return;
    // 提交后的通知允许卸载/升级调用者自身，不再检查其旧租约。
    await _refreshSnapshot(() => !_disposed);
  }

  Future<void> _refreshSnapshot(
    bool Function() current, {
    Map<String, bool>? overrides,
    ({
      List<PluginInstallation> installed,
      Map<String, Map<String, PluginInstallation>> retained,
    })?
    snapshot,
  }) async {
    final nextOverrides = overrides ??
        await _preferences.loadOverrides(isCurrent: current);
    final loadedSnapshot =
        snapshot ?? await _storage.readInstallationSnapshot();
    _check(current);
    final sortedInstalled = [...loadedSnapshot.installed]
      ..sort(
        (a, b) => _comparePluginOrder(
          a.manifest.id,
          a.manifest.name,
          b.manifest.id,
          b.manifest.name,
        ),
      );
    if (_sameJson(nextOverrides, _overrides) &&
        _sameInstallations(sortedInstalled, _installed) &&
        _sameRetained(loadedSnapshot.retained, _retained)) {
      return;
    }
    _overrides = nextOverrides;
    _installed = List.unmodifiable(sortedInstalled);
    _retained = Map.unmodifiable({
      for (final entry in loadedSnapshot.retained.entries)
        entry.key: Map<String, PluginInstallation>.unmodifiable(entry.value),
    });
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    invalidatePending();
    super.dispose();
  }
}

Future<List<int>> _loadAsset(String path) async {
  final bytes = await rootBundle.load(path);
  return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
}

bool _sameJson(Object? first, Object? second) {
  if (first is Map && second is Map) {
    return first.length == second.length &&
        first.keys.every(
          (key) =>
              second.containsKey(key) && _sameJson(first[key], second[key]),
        );
  }
  if (first is List && second is List) {
    return first.length == second.length &&
        Iterable<int>.generate(first.length)
            .every((index) => _sameJson(first[index], second[index]));
  }
  return first == second;
}

bool _sameInstallations(
  List<PluginInstallation> first,
  List<PluginInstallation> second,
) =>
    first.length == second.length &&
    Iterable<int>.generate(first.length)
        .every((index) => _sameInstallation(first[index], second[index]));

bool _sameInstallation(PluginInstallation first, PluginInstallation second) =>
    first.manifest.id == second.manifest.id &&
    first.digest == second.digest &&
    first.installedAt == second.installedAt &&
    first.source == second.source &&
    setEquals(first.grantedCapabilities, second.grantedCapabilities);

bool _sameRetained(
  Map<String, Map<String, PluginInstallation>> first,
  Map<String, Map<String, PluginInstallation>> second,
) =>
    first.length == second.length &&
    first.entries.every((entry) {
      final other = second[entry.key];
      return other != null &&
          other.length == entry.value.length &&
          entry.value.entries.every((version) {
            final installation = other[version.key];
            return installation != null &&
                _sameInstallation(version.value, installation);
          });
    });

void _check(bool Function() isCurrent) {
  if (!isCurrent()) {
    throw const PluginPackageException('stale', '插件操作已失效，请重试');
  }
}
