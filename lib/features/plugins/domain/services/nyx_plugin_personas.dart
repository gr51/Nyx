// 定义普通 Nyx 插件访问当前会话人设与全局人设目录的公共接口。
part of 'nyx_plugin_sdk.dart';

/// 人设公共能力的真实所有权作用域。
enum NyxPersonaScope { session, global }

/// Nyx 宿主公开的人设目录端口；全局目录写入由宿主的人设仓储 owner 完成。
abstract interface class NyxPluginPersonaPorts {
  bool get personaOwnerAvailable;

  Future<Map<String, Object?>?> readCurrentPersona(NyxPluginAccess access);

  Future<Map<String, Object?>> readPersonaCatalog(NyxPluginAccess access);

  Future<List<Map<String, Object?>>> listPersonas(
    NyxPluginAccess access,
    NyxPersonaScope scope,
  );

  Future<Map<String, Object?>?> getPersona(
    NyxPluginAccess access,
    String idOrName, {
    required NyxPersonaScope scope,
  });

  Future<Map<String, Object?>> createPersona(
    NyxPluginAccess access,
    Map<String, Object?> persona, {
    int? expectedRevision,
  });

  Future<Map<String, Object?>> updatePersona(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> persona, {
    int? expectedRevision,
  });

  Future<bool> deletePersona(
    NyxPluginAccess access,
    String idOrName, {
    int? expectedRevision,
  });

  Future<Map<String, Object?>?> setDefaultPersona(
    NyxPluginAccess access,
    String? idOrName, {
    int? expectedRevision,
  });

  Future<Map<String, Object?>?> setSessionPersona(
    NyxPluginAccess access,
    String? idOrName,
  );

  Future<String> importPersonaAvatar(NyxPluginAccess access, Uint8List bytes);
}

/// 普通插件使用的人设访问门面；session 选择与 global 目录写入分开暴露。
final class NyxPluginPersonas {
  NyxPluginPersonas._(this._access, this._ports);

  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;

  NyxPluginPersonaPorts get _owner {
    final ports = _ports;
    if (ports is NyxPluginPersonaPorts &&
        (ports as NyxPluginPersonaPorts).personaOwnerAvailable) {
      return (ports as NyxPluginPersonaPorts);
    }
    throw UnsupportedError('当前会话未提供人设公共能力');
  }

  Future<Map<String, Object?>?> current() =>
      _access._call(() => _owner.readCurrentPersona(_access));

  Future<List<Map<String, Object?>>> list({
    NyxPersonaScope scope = NyxPersonaScope.global,
  }) => _access._call(() => _owner.listPersonas(_access, scope));

  Future<Map<String, Object?>> catalog() =>
      _access._call(() => _owner.readPersonaCatalog(_access));

  Future<Map<String, Object?>?> get(
    String idOrName, {
    NyxPersonaScope scope = NyxPersonaScope.global,
  }) => _access._call(() => _owner.getPersona(_access, idOrName, scope: scope));

  /// 创建全局目录人设；创建后是否成为默认人设由 [isDefault] 控制。
  Future<Map<String, Object?>> create(
    Map<String, Object?> persona, {
    bool isDefault = false,
    int? expectedRevision,
  }) => _write(
    () => _owner.createPersona(_access, {
      ..._copyPersonaMap(persona),
      if (isDefault) 'isDefault': true,
    }, expectedRevision: expectedRevision),
  );

  Future<Map<String, Object?>> update(
    String idOrName,
    Map<String, Object?> persona, {
    bool isDefault = false,
    int? expectedRevision,
  }) => _write(
    () => _owner.updatePersona(_access, idOrName, {
      ..._copyPersonaMap(persona),
      if (isDefault) 'isDefault': true,
    }, expectedRevision: expectedRevision),
  );

  Future<bool> delete(String idOrName, {int? expectedRevision}) => _write(
    () => _owner.deletePersona(
      _access,
      idOrName,
      expectedRevision: expectedRevision,
    ),
  );

  /// null 清除默认人设；其余值按 ID 或唯一名称解析到全局目录。
  Future<Map<String, Object?>?> setDefault(
    String? idOrName, {
    int? expectedRevision,
  }) => _write(
    () => _owner.setDefaultPersona(
      _access,
      idOrName,
      expectedRevision: expectedRevision,
    ),
  );

  /// null 让当前会话回退到全局默认人设；其余值只写当前会话的引用。
  Future<Map<String, Object?>?> setSession([String? idOrName]) =>
      _write(() => _owner.setSessionPersona(_access, idOrName));

  /// 导入静态 PNG/JPEG/WebP 字节到托管人设头像仓并返回不可变引用 ID。
  Future<String> importAvatar(List<int> bytes) {
    final snapshot = Uint8List.fromList(bytes);
    return _write(() => _owner.importPersonaAvatar(_access, snapshot));
  }

  Future<T> _write<T>(Future<T> Function() operation) {
    _access._check();
    _requireActiveAccess(_access);
    return _access._call(operation);
  }
}

Map<String, Object?> _copyPersonaMap(Map<String, Object?> value) =>
    Map<String, Object?>.from(value);
