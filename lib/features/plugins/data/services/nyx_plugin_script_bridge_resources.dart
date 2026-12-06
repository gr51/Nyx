// 资源文档走既有二进制通道；普通 JSON 事件与参数配额保持不变。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptResources on NyxPluginScriptBridge {
  Future<Object?> _resourceOperation(
    String operation,
    Map<String, Object?> args,
  ) async {
    final resources = _host.resources;
    switch (operation) {
      case 'resources.catalog':
        return resources.catalog(scope: _resourceScope(args));
      case 'resources.list':
        return resources.list(_resourceKind(args), scope: _resourceScope(args));
      case 'resources.get':
        final document = await resources.get(
          _resourceKind(args),
          _string(args, 'id'),
          scope: _resourceScope(args),
        );
        _check();
        return _encodeResourceDocument(document?.toJson());
      case 'resources.create':
        final kind = _resourceKind(args), scope = _resourceScope(args);
        final revision = _resourceRevision(args, 'expectedCatalogRevision');
        final content = _decodeResourceContent(args);
        final document = await resources.create(
          kind,
          content,
          scope: scope,
          expectedCatalogRevision: revision,
        );
        _check();
        return _encodeResourceDocument(document.toJson());
      case 'resources.update':
        final kind = _resourceKind(args), scope = _resourceScope(args);
        final id = _string(args, 'id');
        final revision = _resourceRevision(args, 'expectedRevision');
        final catalogRevision = _resourceRevision(
          args,
          'expectedCatalogRevision',
        );
        final content = _decodeResourceContent(args);
        final document = await resources.update(
          kind,
          id,
          content,
          scope: scope,
          expectedRevision: revision,
          expectedCatalogRevision: catalogRevision,
        );
        _check();
        return _encodeResourceDocument(document.toJson());
      case 'resources.delete':
        await resources.delete(
          _resourceKind(args),
          _string(args, 'id'),
          scope: _resourceScope(args),
          expectedRevision: _resourceRevision(args, 'expectedRevision'),
          expectedCatalogRevision: _resourceRevision(
            args,
            'expectedCatalogRevision',
          ),
        );
        return null;
      case 'resources.currentPreset':
        final document = await resources.currentPreset();
        _check();
        return _encodeResourceDocument(document?.toJson());
      case 'resources.currentPersona':
        final document = await resources.currentPersona();
        _check();
        return _encodeResourceDocument(document);
      case 'resources.currentModel':
        final document = await resources.currentModel();
        _check();
        return _encodeResourceDocument(document);
      case 'character.read':
        final document = await resources.currentCharacter();
        _check();
        return _encodeResourceDocument(document);
      default:
        throw _failure('unsupported');
    }
  }

  Object? _encodeResourceDocument(Map<String, Object?>? document) =>
      document == null
      ? null
      : _bytes.encode(utf8.encode(jsonEncode(document)));
}

NyxResourceKind _resourceKind(Map<String, Object?> args) =>
    NyxResourceKind.values.firstWhere(
      (kind) => kind.name == _string(args, 'kind'),
      orElse: () => throw _failure('invalid_arguments'),
    );
NyxResourceScope _resourceScope(Map<String, Object?> args) =>
    NyxResourceScope.values.firstWhere(
      (scope) => scope.name == (args['scope'] ?? 'session'),
      orElse: () => throw _failure('invalid_arguments'),
    );
int _resourceRevision(Map<String, Object?> args, String key) {
  final value = _integer(args, key);
  if (value == null || value < 0 || value > 9007199254740991) {
    throw _failure('invalid_arguments');
  }
  return value;
}

Map<String, Object?> _decodeResourceContent(Map<String, Object?> args) {
  if (args.containsKey('contentBytes') && args.containsKey('content')) {
    throw _failure('invalid_arguments');
  }
  if (args.containsKey('content')) return _map(args['content']);
  final value = args['contentBytes'];
  if (value is! List ||
      value.length > _ScriptByteTransfers.maxFileBytes ||
      value.any((item) => item is! int || item < 0 || item > 255)) {
    throw _failure('invalid_arguments');
  }
  return _map(ResourceCatalogMapper.decodeJson(value.cast<int>()));
}
