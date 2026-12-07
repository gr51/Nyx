// 公开插件私有文件、安装包管理、模型目录和脚本元数据能力，不解释第三方兼容协议。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginUserFilePorts {
  bool get userFilesAvailable;
  Future<Map<String, Object?>?> readUserFile(
    NyxPluginAccess access,
    String path,
  );
  Future<Map<String, Object?>> writeUserFile(
    NyxPluginAccess access,
    String path,
    List<int> bytes, {
    required String mimeType,
  });
  Future<bool> deleteUserFile(NyxPluginAccess access, String path);
}

extension NyxPluginUserFiles on NyxPluginFiles {
  NyxPluginUserFilePorts get _owner => _ports is NyxPluginUserFilePorts
      ? _ports as NyxPluginUserFilePorts
      : throw UnsupportedError('宿主未提供插件文件存储');

  /// 路径属于当前插件的私有文件区，不能读取应用私有文件或其它插件。
  Future<Map<String, Object?>?> read(String path) =>
      _access._call(() => _owner.readUserFile(_access, path));

  Future<Map<String, Object?>> write(
    String path,
    List<int> bytes, {
    String mimeType = 'application/octet-stream',
  }) {
    _access._check();
    _requireActiveAccess(_access);
    if (bytes.length > 16 * 1024 * 1024 ||
        bytes.any((value) => value < 0 || value > 255)) {
      throw ArgumentError('文件内容无效或超过上限');
    }
    final copy = List<int>.unmodifiable(bytes);
    return _access._call(
      () => _owner.writeUserFile(_access, path, copy, mimeType: mimeType),
    );
  }

  Future<bool> delete(String path) {
    _access._check();
    _requireActiveAccess(_access);
    return _access._call(() => _owner.deleteUserFile(_access, path));
  }
}

abstract interface class NyxPluginPackagePorts {
  bool get packageManagementAvailable;
  Future<List<Map<String, Object?>>> listPluginPackages(NyxPluginAccess access);
  Future<Map<String, Object?>> installPluginPackage(
    NyxPluginAccess access,
    String url, {
    String? expectedId,
  });
  Future<Map<String, Object?>> updatePluginPackage(
    NyxPluginAccess access,
    String id, {
    required bool reinstall,
  });
  Future<bool> removePluginPackage(NyxPluginAccess access, String id);
}

/// 插件安装生命周期与运行态服务发现分开，写入由安装仓库执行完整校验与 CAS。
final class NyxPluginPackages {
  NyxPluginPackages._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;

  NyxPluginPackagePorts get _owner => _ports is NyxPluginPackagePorts
      ? _ports as NyxPluginPackagePorts
      : throw UnsupportedError('宿主未提供插件安装管理');

  Future<List<Map<String, Object?>>> list() =>
      _access._call(() => _owner.listPluginPackages(_access));

  Future<Map<String, Object?>> install(String url, {String? expectedId}) =>
      _write(
        () => _owner.installPluginPackage(_access, url, expectedId: expectedId),
      );

  Future<Map<String, Object?>> update(String id, {bool reinstall = false}) =>
      _write(
        () => _owner.updatePluginPackage(_access, id, reinstall: reinstall),
      );

  Future<bool> remove(String id) =>
      _write(() => _owner.removePluginPackage(_access, id));

  Future<T> _write<T>(Future<T> Function() operation) {
    _access._check();
    _requireActiveAccess(_access);
    return _access._call(operation);
  }
}

abstract interface class NyxPluginModelCatalogPorts {
  Future<List<Map<String, Object?>>> listModelProviders(NyxPluginAccess access);
}

extension NyxPluginModelCatalog on NyxPluginModels {
  /// 仅公开目录身份和名称；连接凭据、请求头及端点不随列表泄漏。
  Future<List<Map<String, Object?>>> providers() {
    final owner = _ports;
    if (owner is! NyxPluginModelCatalogPorts) {
      throw UnsupportedError('宿主未提供模型供应商目录');
    }
    return _access._call(
      () => (owner as NyxPluginModelCatalogPorts).listModelProviders(_access),
    );
  }
}

abstract interface class NyxPluginScriptMetadataPorts {
  Future<Map<String, Object?>> replaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  );
}

extension NyxPluginScriptMetadata on NyxPluginScripts {
  Future<Map<String, Object?>> setInfo(String scriptId, String info) {
    _access._check();
    _requireActiveAccess(_access);
    final owner = _ports;
    if (owner is! NyxPluginScriptMetadataPorts) {
      throw UnsupportedError('宿主未提供脚本元数据写入');
    }
    return _access._call(
      () => (owner as NyxPluginScriptMetadataPorts).replaceScriptInfo(
        _access,
        scriptId,
        info,
      ),
    );
  }
}

abstract interface class NyxPluginResourceBindingPorts {
  Future<Map<String, Object?>> readResourceBindings(NyxPluginAccess access);
  Future<int> setGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  });
  Future<int> setCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  });
}

extension NyxPluginResourceBindings on NyxPluginResources {
  NyxPluginResourceBindingPorts get _bindings =>
      _ports is NyxPluginResourceBindingPorts
      ? _ports as NyxPluginResourceBindingPorts
      : throw UnsupportedError('宿主未提供资源绑定');

  Future<Map<String, Object?>> bindings() => _readDocument(
    () async => _resourceMap(await _bindings.readResourceBindings(_access)),
  );

  Future<int> setGlobalBindings(
    List<String> ids, {
    required int expectedCatalogRevision,
  }) {
    final copy = List<String>.unmodifiable(ids);
    return _writeDocument(
      NyxResourceScope.global,
      () => _bindings.setGlobalResourceBindings(
        _access,
        copy,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }

  Future<int> setCharacterBindings(
    String characterId, {
    String? primaryId,
    List<String> additionalIds = const [],
    required int expectedCatalogRevision,
  }) {
    final copy = List<String>.unmodifiable(additionalIds);
    return _writeDocument(
      NyxResourceScope.global,
      () => _bindings.setCharacterResourceBindings(
        _access,
        characterId,
        primaryId,
        copy,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }
}
