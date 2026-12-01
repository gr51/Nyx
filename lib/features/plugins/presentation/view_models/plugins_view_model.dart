// 管理插件包列表、搜索、有限导入预览与确认安装状态，不调用插件运行时。
import 'package:flutter/foundation.dart';

import '../../data/repositories/local_plugin_package_repository.dart';
import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';

final class PluginsViewModel extends ChangeNotifier {
  PluginsViewModel({required this._repository, required this._picker});
  final PluginPackageRepository _repository;
  final Future<List<int>?> Function() _picker;
  String _query = '';
  String? _error;
  bool _busy = false;
  bool _retryImport = false;
  bool _disposed = false;
  List<PluginInstallation> _installed = const [];
  PluginInstallPreview? _preview;
  PluginInstallation? _previous;

  String get query => _query;
  bool get hasQuery => _query.trim().isNotEmpty;
  bool get busy => _busy;
  bool get retryImport => _retryImport;
  String? get error => _error;
  PluginInstallPreview? get preview => _preview;
  PluginInstallation? get previous => _previous;
  bool get supportsUpgrade => _repository is PluginPackageUpgrader;
  List<PluginInstallation> get installed => List.unmodifiable(
    _installed.where((item) {
      final query = _query.trim().toLowerCase();
      return item.manifest.name.toLowerCase().contains(query) ||
          item.manifest.id.contains(query);
    }),
  );

  Future<void> reload() => _run(() async {
    _installed = await _repository.listInstalled();
  });
  Future<void> prepareImport() => _run(() async {
    cancelImport();
    final bytes = await _picker();
    if (bytes != null && !_disposed) {
      final preview = await _repository.preview(bytes);
      if (preview.previousDigest != null) {
        _installed = await _repository.listInstalled();
        _previous = _installed
            .where((item) =>
                item.manifest.id == preview.manifest.id &&
                item.digest == preview.previousDigest)
            .firstOrNull;
        if (_previous == null) {
          throw const PluginPackageException('conflict', '插件版本已变化，请重新预览');
        }
      }
      _preview = preview;
    }
  }, retryImport: true);
  /// 安装即授予清单声明的全部能力；参数仅为旧调用方保留。
  Future<void> confirmImport([Set<PluginCapability>? _]) => _run(() async {
    final preview = _preview;
    cancelImport();
    if (preview == null) return;
    final grants = preview.manifest.capabilities;
    if (preview.previousDigest != null && preview.previousDigest != preview.digest) {
      final repository = _repository;
      if (repository is! PluginPackageUpgrader) {
        throw const PluginPackageException('conflict', '插件仓库不支持升级');
      }
      await (repository as PluginPackageUpgrader).confirmUpgrade(preview, grants: grants);
    } else {
      await _repository.confirm(
        preview,
        grants: grants,
        expectedDigest: preview.previousDigest,
      );
    }
    _installed = await _repository.listInstalled();
  }, retryImport: true);
  void cancelImport() {
    _preview = null;
    _previous = null;
  }

  Future<void> remove(PluginInstallation installation) => _run(() async {
    await _repository.remove(
      installation.manifest.id,
      expectedDigest: installation.digest,
    );
    _installed = await _repository.listInstalled();
  });
  void updateQuery(String value) {
    if (value == _query) return;
    _query = value;
    _notify();
  }

  void clearQuery() => updateQuery('');
  void clearError() {
    _error = null;
    _notify();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool retryImport = false,
  }) async {
    if (_busy || _disposed) return;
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

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
