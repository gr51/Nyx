// 资源文档走既有二进制通道；普通 JSON 事件与参数配额保持不变。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptResources on NyxPluginScriptBridge {
  Future<Object?> _resourceOperation(
    String operation,
    Map<String, Object?> args,
  ) async {
    final resources = _host.resources;
    switch (operation) {
      case 'resources.bindings':
        final document = await resources.bindings();
        _check();
        return _encodeResourceDocument(document);
      case 'resources.setGlobalBindings':
        final ids = _list(args, 'ids');
        if (ids.any((id) => id is! String)) throw _failure('invalid_arguments');
        return resources.setGlobalBindings(
          ids.cast<String>(),
          expectedCatalogRevision: _resourceRevision(
            args,
            'expectedCatalogRevision',
          ),
        );
      case 'resources.setCharacterBindings':
        final ids = _list(args, 'additionalIds');
        if (ids.any((id) => id is! String)) throw _failure('invalid_arguments');
        return resources.setCharacterBindings(
          _string(args, 'characterId'),
          primaryId: _nullableString(args, 'primaryId'),
          additionalIds: ids.cast<String>(),
          expectedCatalogRevision: _resourceRevision(
            args,
            'expectedCatalogRevision',
          ),
        );
      case 'resources.selection':
        return _encodeResourceDocument(await resources.selection());
      case 'resources.setSelection':
        if (args.containsKey('overrides') &&
            (args.containsKey('contentBytes') || args.containsKey('content'))) {
          throw _failure('invalid_arguments');
        }
        await resources.setSelection(
          args.containsKey('overrides')
              ? _map(args['overrides'])
              : _decodeResourceContent(args),
          expectedSessionRevision: _resourceRevision(
            args,
            'expectedSessionRevision',
          ),
        );
        return null;
      case 'resources.setDefaultPreset':
        return resources.setDefaultPreset(
          _nullableString(args, 'id'),
          expectedCatalogRevision: _resourceRevision(
            args,
            'expectedCatalogRevision',
          ),
        );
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
        return _encodeResourceDocumentAsync(document?.toJson());
      case 'resources.getMany':
        final kind = _resourceKind(args);
        final scope = _resourceScope(args);
        final rawIds = _list(args, 'ids');
        if (rawIds.length > 512 || rawIds.any((id) => id is! String)) {
          throw _failure('invalid_arguments');
        }
        final contentScriptType = _nullableString(args, 'contentScriptType');
        if (contentScriptType != null &&
            (kind != NyxResourceKind.regex || contentScriptType.isEmpty)) {
          throw _failure('invalid_arguments');
        }
        final ids = rawIds.cast<String>();
        final documents = await resources.getMany(kind, ids, scope: scope);
        _check();
        // 按请求顺序保留缺失项和修订号，只有匹配的正则需要跨桥传输正文。
        final items = <Map<String, Object?>?>[];
        for (final doc in documents) {
          if (doc == null ||
              contentScriptType == null ||
              doc.content['scriptType'] == contentScriptType) {
            items.add(doc?.toJson());
            continue;
          }
          items.add({
            'kind': doc.kind.name,
            'scope': doc.scope.name,
            'catalogRevision': doc.catalogRevision,
            'contentOmitted': true,
            'content': {
              'id': doc.id,
              'revision': doc.revision,
              'scriptType': doc.content['scriptType'],
            },
          });
        }
        return _encodeResourceDocumentAsync({'items': items});
      case 'resources.create':
        final kind = _resourceKind(args), scope = _resourceScope(args);
        final revision = _resourceRevision(args, 'expectedCatalogRevision');
        final content = await _decodeResourceContentAsync(args);
        _check();
        final document = await resources.create(
          kind,
          content,
          scope: scope,
          expectedCatalogRevision: revision,
        );
        _check();
        return _encodeResourceDocumentAsync(document.toJson());
      case 'resources.update':
        final kind = _resourceKind(args), scope = _resourceScope(args);
        final id = _string(args, 'id');
        final revision = _resourceRevision(args, 'expectedRevision');
        final catalogRevision = _resourceRevision(
          args,
          'expectedCatalogRevision',
        );
        final sessionRevision = args.containsKey('expectedSessionRevision')
            ? _resourceRevision(args, 'expectedSessionRevision')
            : null;
        final content = await _decodeResourceContentAsync(args);
        _check();
        final document = await resources.update(
          kind,
          id,
          content,
          scope: scope,
          expectedRevision: revision,
          expectedCatalogRevision: catalogRevision,
          expectedSessionRevision: sessionRevision,
        );
        _check();
        return _encodeResourceDocumentAsync(document.toJson());
      case 'resources.replaceCollection':
        const fields = {
          'kind',
          'scope',
          'itemsBytes',
          'expectedCatalogRevision',
        };
        if (args.keys.any((key) => !fields.contains(key))) {
          throw _failure('invalid_arguments');
        }
        final kind = _resourceKind(args), scope = _resourceScope(args);
        if (kind != NyxResourceKind.regex || scope != NyxResourceScope.global) {
          throw _failure('unsupported');
        }
        final revision = _resourceRevision(args, 'expectedCatalogRevision');
        final items = _decodeResourceItems(args);
        final result = await resources.replaceCollection(
          kind,
          items,
          scope: scope,
          expectedCatalogRevision: revision,
        );
        _check();
        return _encodeResourceDocument(result);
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
      case 'characters.documents.read':
        final document = await _host.characters.documents.read(
          _nullableString(args, 'idOrName') ?? 'current',
        );
        _check();
        return _encodeResourceDocumentAsync(document?.toJson());
      case 'characters.documents.readVersioned':
        final fields = _documentProjectionFields(args['fields']);
        final stopwatch = Stopwatch()..start();
        final document = await _host.characters.documents.readVersioned(
          _nullableString(args, 'idOrName') ?? 'current',
          revision: _nullableString(args, 'revision'),
          fields: fields,
        );
        _check();
        final Uint8List rawBytes;
        if (document['unchanged'] == true) {
          rawBytes = utf8.encode(jsonEncode(document));
        } else {
          rawBytes = await Isolate.run(() => utf8.encode(jsonEncode(document)));
          _check();
        }
        final encoded = _bytes.takeEncoded(rawBytes);
        stopwatch.stop();
        debugPrint(
          '[nyx-perf] bridge characters.documents.readVersioned '
          'unchanged=${document['unchanged'] == true} '
          'fields=${fields?.join(",") ?? "*"} '
          'jsonBytes=${rawBytes.length} '
          'totalMs=${stopwatch.elapsedMilliseconds}',
        );
        return encoded;
      case 'characters.documents.presentation':
        if (args.isNotEmpty) throw _failure('invalid_arguments');
        final presentation = await _host.characters.documents.presentation();
        _check();
        return _encodeResourceDocument(presentation);
      case 'characters.documents.replace':
        final content = await _decodeResourceContentAsync(
          args,
          key: 'contentBytes',
        );
        _check();
        final expected = await _decodeResourceContentAsync(
          args,
          key: 'expectedBytes',
        );
        _check();
        final portrait = _decodeImageBytes(
          args,
          bytesKey: 'portraitBytes',
          base64Key: 'portraitBase64',
          required: false,
        );
        return _encodeResourceDocumentAsync(
          await _host.characters.documents.replace(
            _string(args, 'characterId'),
            content,
            expected: expected,
            portrait: portrait,
            expectedSessionRevision: args.containsKey('expectedSessionRevision')
                ? _resourceRevision(args, 'expectedSessionRevision')
                : null,
            alreadyIsolated: true,
          ),
        );
      default:
        throw _failure('unsupported');
    }
  }

  Object? _encodeResourceDocument(Map<String, Object?>? document) =>
      document == null
      ? null
      : _bytes.takeEncoded(utf8.encode(jsonEncode(document)));

  Future<Object?> _encodeResourceDocumentAsync(
    Map<String, Object?>? document,
  ) async {
    if (document == null) return null;
    final encoded = await Isolate.run(() => utf8.encode(jsonEncode(document)));
    _check();
    return _bytes.takeEncoded(encoded);
  }
}

List<String>? _documentProjectionFields(Object? raw) {
  if (raw == null) return null;
  if (raw is! List || raw.isEmpty || raw.length > 32) {
    throw _failure('invalid_arguments');
  }
  final result = <String>[];
  for (final item in raw) {
    if (item is! String || item.isEmpty || item.length > 128) {
      throw _failure('invalid_arguments');
    }
    result.add(item);
  }
  return List<String>.unmodifiable(result);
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

List<Map<String, Object?>> _decodeResourceItems(Map<String, Object?> args) {
  final bytes = args['itemsBytes'];
  if (bytes is! List ||
      bytes.any((item) => item is! int || item < 0 || item > 255)) {
    throw _failure('invalid_arguments');
  }
  final Object? decoded;
  try {
    decoded = ResourceCatalogMapper.decodeJson(bytes.cast<int>());
  } on ResourceCatalogException catch (error) {
    if (error.issue == ResourceCatalogIssue.corrupt) {
      throw _failure('invalid_arguments');
    }
    rethrow;
  }
  if (decoded is! List ||
      decoded.length > NyxPluginResourceCollectionPorts.maxItems) {
    throw _failure('invalid_arguments');
  }
  return [for (final item in decoded) Map<String, Object?>.of(_map(item))];
}

Future<Map<String, Object?>> _decodeResourceContentAsync(
  Map<String, Object?> args, {
  String key = 'contentBytes',
}) async {
  if (args.containsKey(key) && args.containsKey('content')) {
    throw _failure('invalid_arguments');
  }
  if (key == 'contentBytes' && args.containsKey('content')) {
    return _map(args['content']);
  }
  final value = args[key];
  if (value is! List) throw _failure('invalid_arguments');
  if (value.length < 32 * 1024) {
    return _decodeResourceContent(args, key: key);
  }
  final Uint8List bytes;
  if (value is Uint8List) {
    bytes = value;
  } else {
    final list = Uint8List(value.length);
    for (var i = 0; i < value.length; i++) {
      final item = value[i];
      if (item is! int || item < 0 || item > 255) {
        throw _failure('invalid_arguments');
      }
      list[i] = item;
    }
    bytes = list;
  }
  try {
    final decoded = await Isolate.run(() {
      final parsed = decodeBoundedResourceJson(
        utf8.decode(bytes),
        maxDepth: 64,
      );
      if (parsed is! Map<String, dynamic>) throw const FormatException();
      return parsed.cast<String, Object?>();
    });
    return decoded;
  } on ResourceJsonLimit {
    throw _failure('invalid_arguments');
  } on FormatException {
    throw _failure('invalid_arguments');
  }
}

Map<String, Object?> _decodeResourceContent(
  Map<String, Object?> args, {
  String key = 'contentBytes',
}) {
  if (args.containsKey(key) && args.containsKey('content')) {
    throw _failure('invalid_arguments');
  }
  if (key == 'contentBytes' && args.containsKey('content')) {
    return _map(args['content']);
  }
  final value = args[key];
  if (value is! List ||
      value.any((item) => item is! int || item < 0 || item > 255)) {
    throw _failure('invalid_arguments');
  }
  // 角色卡文档是任意外部 JSON，嵌套深度可超过资源目录的 8 层；
  // 仍复用有界扫描拒绝重复键与非有限数值，但不套用目录的深度上限。
  try {
    final decoded = decodeBoundedResourceJson(
      utf8.decode(value.cast<int>()),
      maxDepth: 64,
    );
    if (decoded is! Map<String, dynamic>) throw const FormatException();
    return decoded.cast<String, Object?>();
  } on ResourceJsonLimit {
    throw _failure('invalid_arguments');
  } on FormatException {
    throw _failure('invalid_arguments');
  }
}

Uint8List? _decodeImageBytes(
  Map<String, Object?> args, {
  required String bytesKey,
  required String base64Key,
  required bool required,
}) {
  final hasBytes = args.containsKey(bytesKey) && args[bytesKey] != null;
  final hasBase64 = args.containsKey(base64Key) && args[base64Key] != null;
  if (hasBytes && hasBase64) throw _failure('invalid_arguments');
  if (hasBytes) {
    final bytes = _scriptBytes(args[bytesKey]);
    if (bytes.isEmpty) {
      throw _failure('invalid_arguments');
    }
    return Uint8List.fromList(bytes);
  }
  if (hasBase64) {
    final raw = _string(args, base64Key).trim();
    if (raw.isEmpty) {
      throw _failure('invalid_arguments');
    }
    var payload = raw;
    if (raw.startsWith('data:')) {
      final match = RegExp(
        r'^data:image/(?:png|jpeg|jpg|webp);base64,([A-Za-z0-9+/=\s]+)$',
        caseSensitive: false,
      ).firstMatch(raw);
      if (match == null) throw _failure('invalid_arguments');
      payload = match.group(1)!;
    }
    final Uint8List decoded;
    try {
      decoded = base64Decode(payload.replaceAll(RegExp(r'\s+'), ''));
    } on FormatException {
      throw _failure('invalid_arguments');
    }
    if (decoded.isEmpty) {
      throw _failure('invalid_arguments');
    }
    return decoded;
  }
  if (required) throw _failure('invalid_arguments');
  return null;
}
