// 公开原始文件导入端口，将解析与受租约保护的发布交给宿主真实资源所有者。
part of 'nyx_plugin_sdk.dart';

enum NyxPluginImportKind { character, chat, preset, worldbook, regex }

/// 宿主只接受声明种类的导入结果；资源默认保存到当前会话，显式 global 写入共享目录。
abstract interface class NyxPluginImportPorts {
  bool canImportRaw(NyxPluginImportKind kind);

  Future<Map<String, Object?>> importRaw(
    NyxPluginAccess access,
    String name,
    List<int> bytes, {
    required NyxPluginImportKind kind,
    required NyxResourceScope scope,
    String? mimeType,
  });
}

extension NyxPluginImportsHost on NyxPluginHostContext {
  NyxPluginImports get imports => NyxPluginImports._(this);
}

final class NyxPluginImports {
  const NyxPluginImports._(this._host);

  final NyxPluginHostContext _host;
  static const maxBytes = 64 * 1024 * 1024;

  NyxPluginImportPorts get _owner {
    final ports = _host._ports;
    if (ports is! NyxPluginImportPorts) {
      throw UnsupportedError('宿主未提供原始文件导入端口');
    }
    return ports as NyxPluginImportPorts;
  }

  bool available(NyxPluginImportKind kind) {
    _host._access.checkCurrent();
    final ports = _host._ports;
    return ports is NyxPluginImportPorts &&
        (ports as NyxPluginImportPorts).canImportRaw(kind);
  }

  /// character 保存到角色库，chat 新建同角色会话且保留当前会话；scope 只控制资源导入。
  Future<Map<String, Object?>> raw({
    required NyxPluginImportKind kind,
    required String name,
    required List<int> bytes,
    NyxResourceScope scope = NyxResourceScope.session,
    String? mimeType,
  }) async {
    _host._requireActive();
    if (name.trim().isEmpty ||
        name.length > 512 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) ||
        bytes.isEmpty ||
        bytes.length > maxBytes ||
        bytes.any((byte) => byte < 0 || byte > 255) ||
        mimeType != null &&
            (mimeType.isEmpty ||
                mimeType.length > 128 ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(mimeType))) {
      throw ArgumentError('导入文件参数无效');
    }
    final copy = List<int>.unmodifiable(bytes);
    return _host._write('imports.write', () async {
      final owner = _owner;
      if (!owner.canImportRaw(kind)) {
        throw UnsupportedError('当前会话未提供该种类的导入所有者');
      }
      return _resourceMap(
        await owner.importRaw(
          _host._access,
          name,
          copy,
          kind: kind,
          scope: scope,
          mimeType: mimeType,
        ),
      );
    });
  }
}
