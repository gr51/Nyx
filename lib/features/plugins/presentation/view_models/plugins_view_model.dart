// 管理统一插件目录的搜索筛选、安装状态和包操作恢复，不调用会话插件运行时。
import 'package:flutter/foundation.dart';

import '../../data/services/plugin_package_downloader.dart';
import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';

enum PluginRegistryFilter { all, enabled, disabled, installed, attention }

final class PluginsViewModel extends ChangeNotifier {
  PluginsViewModel({
    required this._repository,
    required this._picker,
    DownloadPluginPackage? downloader,
  }) : _downloader = downloader ?? downloadPluginPackage {
    if (_repository case final ChangeNotifier listenable) {
      listenable.addListener(_onRepositoryChanged);
    }
  }

  final PluginInstallationRepository _repository;
  final Future<List<int>?> Function() _picker;
  final DownloadPluginPackage _downloader;
  PluginInstallationRepository get pluginRepository => _repository;
  String _query = '';
  List<String> _searchTerms = const [];
  PluginRegistryFilter _filter = PluginRegistryFilter.all;
  String? _error;
  bool _busy = false;
  bool _retryImport = false;
  bool _loadingPackages = false;
  String? _packageLoadError;
  bool _disposed = false;
  List<PluginRegistryEntry> _entries = const [];
  PluginInstallPreview? _preview;
  PluginInstallation? _previous;
  Future<void> Function()? _retryAction;
  Future<void> Function()? _importRetry;
  final _pendingBuiltins = <String>{};
  final _failedBuiltinChanges = <String, bool>{};
  final _pendingBuiltinInstallChanges = <String>{};
  final _failedBuiltinInstallChanges = <String, bool>{};

  String get query => _query;
  bool get hasQuery => _searchTerms.isNotEmpty;
  PluginRegistryFilter get filter => _filter;
  bool get hasFilters => hasQuery || _filter != PluginRegistryFilter.all;
  bool get busy => _busy;
  bool get retryImport => _retryImport;
  bool get loadingPackages => _loadingPackages;
  String? get packageLoadError => _packageLoadError;
  bool get packageLoadFailed => _packageLoadError != null;
  bool get showsPackages => true;
  String? get error => _error;
  PluginInstallPreview? get preview => _preview;
  PluginInstallation? get previous => _previous;
  bool get supportsUpgrade => true;

  bool _matches(String text) {
    final normalized = text.toLowerCase();
    return _searchTerms.every(normalized.contains);
  }

  int get totalCount => _entries.length;

  List<PluginRegistryEntry> get entries => List.unmodifiable(
    _entries.where((entry) {
      final matchesFilter = switch (_filter) {
        PluginRegistryFilter.all => true,
        PluginRegistryFilter.enabled => entry.enabled,
        PluginRegistryFilter.disabled => entry.installed && !entry.enabled,
        PluginRegistryFilter.installed => entry.installed,
        PluginRegistryFilter.attention =>
          entry.isAppProvided &&
              (builtinSaveFailed(entry.record.id) ||
                  builtinInstallFailed(entry.record.id)),
      };
      return matchesFilter &&
          _matches(
            '${entry.record.name} ${entry.record.id} ${entry.record.version} ${entry.summary ?? ''}',
          );
    }),
  );

  bool isBuiltinBusy(String id) => _pendingBuiltins.contains(id);
  bool builtinSaveFailed(String id) => _failedBuiltinChanges.containsKey(id);
  bool isBuiltinInstallBusy(String id) =>
      _pendingBuiltinInstallChanges.contains(id);
  bool builtinInstallFailed(String id) =>
      _failedBuiltinInstallChanges.containsKey(id);
  bool isEntryBusy(String id) =>
      isBuiltinBusy(id) || isBuiltinInstallBusy(id);
  bool isEntryFailed(String id) =>
      builtinSaveFailed(id) || builtinInstallFailed(id);
  bool get hasBuiltinFailures =>
      _failedBuiltinChanges.isNotEmpty ||
      _failedBuiltinInstallChanges.isNotEmpty;

  Future<void> retryEntry(String id) async {
    if (builtinInstallFailed(id)) {
      await retryBuiltinInstallChange(id);
    } else if (builtinSaveFailed(id)) {
      await retryBuiltinChange(id);
    }
  }

  Future<void> setBuiltinEnabled(String id, bool enabled) async {
    final controller = pluginRepository;
    if (_disposed || !_pendingBuiltins.add(id)) return;
    _failedBuiltinChanges.remove(id);
    _notify();
    try {
      await controller.setBuiltinEnabled(id, enabled);
      await _refreshPackages();
    } catch (_) {
      _failedBuiltinChanges[id] = enabled;
    } finally {
      _pendingBuiltins.remove(id);
      _notify();
    }
  }

  Future<void> retryBuiltinChange(String id) async {
    final enabled = _failedBuiltinChanges[id];
    if (enabled != null) await setBuiltinEnabled(id, enabled);
  }

  Future<void> setBuiltinInstalled(String id, bool installed) async {
    final controller = pluginRepository;
    if (_disposed || !_pendingBuiltinInstallChanges.add(id)) {
      return;
    }
    _failedBuiltinInstallChanges.remove(id);
    _notify();
    try {
      await controller.setBuiltinInstalled(id, installed);
      await _refreshPackages();
    } catch (_) {
      _failedBuiltinInstallChanges[id] = installed;
    } finally {
      _pendingBuiltinInstallChanges.remove(id);
      _notify();
    }
  }

  Future<void> retryBuiltinInstallChange(String id) async {
    final installed = _failedBuiltinInstallChanges[id];
    if (installed != null) await setBuiltinInstalled(id, installed);
  }

  Future<void> _refreshPackages() async {
    final entries = await _repository.listRegistryEntries();
    if (_disposed) return;
    _entries = entries;
    _packageLoadError = null;
  }

  Future<void> reload() => _run(() async {
    _loadingPackages = _entries.isEmpty;
    _packageLoadError = null;
    if (_loadingPackages) _notify();
    try {
      await _refreshPackages();
    } on PluginPackageException catch (error) {
      _packageLoadError = error.message;
    } catch (_) {
      _packageLoadError = '插件目录读取失败，请重新加载';
    } finally {
      _loadingPackages = false;
    }
  }, retry: reload);

  Future<void> prepareImport() => _run(
    () async {
      _importRetry = prepareImport;
      cancelImport();
      final bytes = await _picker();
      if (bytes != null && !_disposed) await _previewBytes(bytes);
    },
    retry: prepareImport,
    retryImport: true,
  );

  Future<void> prepareImportFromUrl(String rawUrl) => _run(
    () async {
      _importRetry = () => prepareImportFromUrl(rawUrl);
      cancelImport();
      final uri = parsePluginPackageUrl(rawUrl);
      final bytes = await _downloader(uri);
      if (!_disposed) await _previewBytes(bytes);
    },
    retry: () => prepareImportFromUrl(rawUrl),
    retryImport: true,
  );

  Future<void> _previewBytes(List<int> bytes) async {
    final preview = await _repository.preview(bytes);
    if (preview.previousDigest != null) {
      await _refreshPackages();
      _previous = _entries
          .map((entry) => entry.installation)
          .whereType<PluginInstallation>()
          .where(
            (item) =>
                item.manifest.id == preview.manifest.id &&
                item.digest == preview.previousDigest,
          )
          .firstOrNull;
      if (_previous == null) {
        throw const PluginPackageException('conflict', '插件版本已变化，请重新预览');
      }
    }
    _preview = preview;
  }

  /// 安装即授予清单声明的全部能力；参数仅为旧调用方保留。
  Future<void> confirmImport([Set<PluginCapability>? _]) => _run(
    () async {
      final preview = _preview;
      cancelImport();
      if (preview == null) return;
      final grants = preview.manifest.capabilities;
      if (preview.previousDigest != null &&
          preview.previousDigest != preview.digest) {
        await _repository.confirmUpgrade(preview, grants: grants);
      } else {
        await _repository.confirm(
          preview,
          grants: grants,
          expectedDigest: preview.previousDigest,
        );
      }
      await _refreshPackages();
    },
    retry: _importRetry ?? prepareImport,
    retryImport: true,
  );

  void cancelImport() {
    _preview = null;
    _previous = null;
  }

  Future<void> remove(PluginRegistryEntry entry) => _run(() async {
    if (entry.isAppProvided) {
      await _repository.setBuiltinInstalled(entry.record.id, false);
      await _refreshPackages();
      return;
    }
    final installation = entry.installation;
    if (installation == null) return;
    await _repository.remove(
      installation.manifest.id,
      expectedDigest: installation.digest,
    );
    await _refreshPackages();
  }, retry: reload);

  Future<void> retry() async {
    await (_retryAction ?? reload)();
  }

  void updateQuery(String value) {
    if (value == _query) return;
    _query = value;
    final query = value.trim().toLowerCase();
    _searchTerms = query.isEmpty ? const [] : query.split(RegExp(r'\s+'));
    _notify();
  }

  void updateFilter(PluginRegistryFilter filter) {
    if (filter == _filter) return;
    _filter = filter;
    _notify();
  }

  void clearQuery() => updateQuery('');

  void clearFilters() {
    _query = '';
    _searchTerms = const [];
    _filter = PluginRegistryFilter.all;
    _notify();
  }

  void clearError() {
    _error = null;
    _notify();
  }

  Future<void> _run(
    Future<void> Function() action, {
    required Future<void> Function() retry,
    bool retryImport = false,
  }) async {
    if (_busy || _disposed) return;
    _retryAction = retry;
    _retryImport = retryImport;
    _busy = true;
    _error = null;
    _notify();
    try {
      await action();
    } on PluginPackageException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = '插件操作失败，请重试';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _onRepositoryChanged() {
    if (_disposed) return;
    if (_busy ||
        _pendingBuiltins.isNotEmpty ||
        _pendingBuiltinInstallChanges.isNotEmpty) {
      _notify();
      return;
    }
    _refreshPackages()
        .then((_) => _notify())
        .catchError((Object _) => _notify());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_repository case final ChangeNotifier listenable) {
      listenable.removeListener(_onRepositoryChanged);
    }
    super.dispose();
  }
}
