// 定义普通插件可调用的资源默认值与会话选择公共契约，并复用真实资源 owner。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginResourceSelectionPorts {
  Future<Map<String, Object?>> readResourceSelection(NyxPluginAccess access);

  Future<void> updateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  });

  Future<int> setDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  });
}

/// 可选独立正则读取端口，避免 `resources.selection()` 附带全量正则正文。
abstract interface class NyxPluginRegexSelectionPorts {
  Future<Map<String, Object?>> readRegexRules(NyxPluginAccess access);
}

extension NyxPluginResourceSelectionApi on NyxPluginResources {
  Future<Map<String, Object?>> selection() {
    _requireSelection('resources.read');
    final ports = _selectionPorts;
    return _access._call(
      () async => _resourceMap(await ports.readResourceSelection(_access)),
    );
  }

  Future<Map<String, Object?>?> regexRules() {
    _requireSelection('resources.read');
    final ports = _ports;
    if (ports is NyxPluginRegexSelectionPorts) {
      final regexPorts = ports as NyxPluginRegexSelectionPorts;
      return _access._call(
        () async => _resourceMap(await regexPorts.readRegexRules(_access)),
      );
    }
    return Future<Map<String, Object?>?>.value(null);
  }

  Future<void> setSelection(
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) {
    _requireSelection('resources.write');
    final ports = _selectionPorts;
    final copy = _resourceMap(overrides);
    return _writeDocument(
      NyxResourceScope.session,
      () => ports.updateResourceSelection(
        _access,
        copy,
        expectedSessionRevision: expectedSessionRevision,
      ),
    );
  }

  Future<int> setDefaultPreset(
    String? id, {
    required int expectedCatalogRevision,
  }) {
    _requireSelection('resources.write');
    final ports = _selectionPorts;
    return _writeDocument(
      NyxResourceScope.global,
      () => ports.setDefaultPreset(
        _access,
        id,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }

  NyxPluginResourceSelectionPorts get _selectionPorts =>
      _ports is NyxPluginResourceSelectionPorts
      ? _ports as NyxPluginResourceSelectionPorts
      : throw UnsupportedError('宿主尚未提供资源选择能力');

  void _requireSelection(String permission) {
    _require(permission);
  }
}
