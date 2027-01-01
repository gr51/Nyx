// 将脚本原始导入与显示格式化、刷新请求转交公开 SDK，复用文档字节传输。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptImports on NyxPluginScriptBridge {
  Object? _importsOperation(String operation, Map<String, Object?> args) {
    if (operation != 'imports.raw') throw _failure('unsupported');
    final kindName = _string(args, 'kind');
    final kind = NyxPluginImportKind.values
        .where((value) => value.name == kindName)
        .firstOrNull;
    final scopeName = _nullableString(args, 'scope') ?? 'session';
    final scope = NyxResourceScope.values
        .where((value) => value.name == scopeName)
        .firstOrNull;
    if (kind == null || scope == null) throw _failure('invalid_arguments');
    final bytes = _scriptBytes(args['bytes']);
    final name = _string(args, 'name');
    final mimeType = _nullableString(args, 'mimeType');
    return _longOperation(
      args,
      () => _encodeJsonDocument(
        _host.imports.raw(
          kind: kind,
          name: name,
          bytes: bytes,
          scope: scope,
          mimeType: mimeType,
        ),
      ),
    );
  }

  Object? _displayOperation(String operation, Map<String, Object?> args) {
    switch (operation) {
      case 'display.format':
        final depth = args['depth'];
        if (depth != null && (depth is! num || !depth.isFinite)) {
          throw _failure('invalid_arguments');
        }
        return _longOperation(args, () async {
          final result = await _host.display.format(
            _string(args, 'text'),
            source: _nullableString(args, 'source') ?? 'ai_output',
            destination: _nullableString(args, 'destination') ?? 'display',
            depth: depth as num?,
            characterName: _nullableString(args, 'characterName'),
          );
          _check();
          return {'text': result};
        });
      case 'display.refresh':
        final index = _integer(args, 'index');
        if (index == null || index < 0 || index >= 4096) {
          throw _failure('invalid_arguments');
        }
        return _longOperation(
          args,
          () => _encodeJsonDocument(_host.display.refresh(index)),
        );
      default:
        throw _failure('unsupported');
    }
  }
}
