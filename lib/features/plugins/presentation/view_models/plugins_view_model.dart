// 管理插件包列表、搜索、有限导入预览与确认安装状态，不调用插件运行时。
import 'package:flutter/foundation.dart';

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

  String get query => _query;
  bool get hasQuery => _query.trim().isNotEmpty;
  bool get busy => _busy;
  bool get retryImport => _retryImport;
  String? get error => _error;
  PluginInstallPreview? get preview => _preview;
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
    _preview = null;
    final bytes = await _picker();
    if (bytes != null && !_disposed) {
      _preview = await _repository.preview(bytes);
    }
  }, retryImport: true);
  Future<void> confirmImport(Set<PluginCapability> grants) => _run(() async {
    final preview = _preview;
    _preview = null;
    if (preview == null) return;
    await _repository.confirm(
      preview,
      grants: grants,
      expectedDigest: preview.previousDigest,
    );
    _installed = await _repository.listInstalled();
  }, retryImport: true);
  void cancelImport() {
    _preview = null;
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
