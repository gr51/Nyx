// 协调插件包管理与插件独立用户文件读写。
part of 'chat_native_plugin_host.dart';

extension _ChatNativePluginPackagesFiles on ChatNativePluginHost {
  bool get _hostPackageManagementAvailable =>
      packages is PluginInstallationRepository && isCurrent;

  Future<List<Map<String, Object?>>> _hostListPluginPackages(
    NyxPluginAccess access,
  ) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.list();
    _check(access);
    return result;
  }

  Future<Map<String, Object?>> _hostInstallPluginPackage(
    NyxPluginAccess access,
    String url, {
    String? expectedId,
  }) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.install(
      url,
      expectedId: expectedId,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  Future<Map<String, Object?>> _hostUpdatePluginPackage(
    NyxPluginAccess access,
    String id, {
    required bool reinstall,
  }) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.update(
      id,
      reinstall: reinstall,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  Future<bool> _hostRemovePluginPackage(NyxPluginAccess access, String id) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.remove(
      id,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  bool get _hostUserFilesAvailable => isCurrent;

  Future<Map<String, Object?>?> _hostReadUserFile(
    NyxPluginAccess access,
    String path,
  ) async {
    _check(access);
    final value = await _userFiles.read(pluginId: access.pluginId, path: path);
    _check(access);
    if (value == null) return null;
    return {
      'path': value.metadata.path,
      'mimeType': value.metadata.mimeType,
      'bytes': value.bytes,
    };
  }

  Future<Map<String, Object?>> _hostWriteUserFile(
    NyxPluginAccess access,
    String path,
    List<int> bytes, {
    required String mimeType,
  }) async {
    _check(access);
    final value = await _userFiles.write(
      pluginId: access.pluginId,
      path: path,
      bytes: Uint8List.fromList(bytes),
      mimeType: mimeType,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return {
      'path': value.path,
      'mimeType': value.mimeType,
      'byteLength': value.byteLength,
    };
  }

  Future<bool> _hostDeleteUserFile(NyxPluginAccess access, String path) async {
    _check(access);
    final deleted = await _userFiles.delete(
      pluginId: access.pluginId,
      path: path,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return deleted;
  }

}
