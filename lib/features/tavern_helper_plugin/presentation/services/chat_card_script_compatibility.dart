// 实现 Tavern Helper 可映射到 Nyx 真实仓储的角色、导入与脚本读取兼容入口。
part of 'chat_card_script_host.dart';

extension ChatCardScriptCompatibility on ChatCardScriptHost {
  Future<Object?> _dispatchCompatibilityOperation(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
    required Future<void> requestRevoked,
    CompatibilityScriptLease? nativeLease,
  }) async {
    if (requestCurrent == null || nativeLease == null) {
      throw StateError('unavailable');
    }
    _check(requestCurrent);
    switch (method) {
      case 'character.import':
        return _importCharacter(params, requestCurrent);
      case 'chat.import':
        return _importChat(params, requestCurrent);
      case 'preset.import':
        return _importPreset(params, requestCurrent);
      case 'worldbook.import':
        return _importWorldbook(params, requestCurrent);
      case 'script.info':
      case 'script.name':
      case 'script.trees':
        return _readCharacterScripts(method, params, requestCurrent);
      case 'character.create':
      case 'character.createOrReplace':
      case 'character.delete':
      case 'character.update':
        return _mutateCharacter(method, params, requestCurrent);
      case 'script.trees.replace':
      case 'script.trees.update':
        return _writeCharacterScripts(method, params, requestCurrent);
      case 'model.list':
        return _listModels(params, requestCurrent);
      case 'message.displayed':
        return _displayedMessage(params, requestCurrent);
      case 'macro.like.register':
      case 'macro.like.unregister':
        return _macroLike(method, params, requestCurrent);
      case 'extension.catalog':
      case 'file.read':
      case 'file.write':
      case 'file.delete':
      case 'extension.install':
      case 'extension.uninstall':
      case 'extension.reinstall':
      case 'extension.update':
      case 'script.info.replace':
      case 'worldbook.character.replace':
      case 'worldbook.character.rebind':
      case 'worldbook.global.rebind':
      case 'preset.proxy.names':
      case 'version.frontend.update':
      case 'version.helper.update':
        return _dispatchManagement(method, params, requestCurrent);
      default:
        throw StateError('unavailable');
    }
  }

  Future<Object?> _mutateCharacter(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    final api = _nyx;
    if (api == null) throw StateError('unavailable');
    ChatCardScriptHost._keys(params, const {
      'name',
      'character',
      'delete_chats',
    });
    final name = params['name'];
    if (name is! String || name.isEmpty || name == 'current') {
      throw StateError('invalid');
    }
    final imported = await api.characters.list();
    final matches = imported
        .where((item) => item['id'] == name || item['name'] == name)
        .toList();
    if (matches.length > 1) throw StateError('conflict');
    final original = matches.singleOrNull;
    if (method == 'character.delete') {
      if (original == null) return {'deleted': false};
      final deleted = await api.characters.delete(
        original['id'] as String,
        deleteChats: params['delete_chats'] == true,
      );
      _check(current);
      return {'deleted': deleted};
    }
    final raw = params['character'];
    if (raw is! Map<String, Object?>) throw StateError('invalid');
    if (original == null) {
      if (method == 'character.update') throw StateError('unavailable');
      final created = await api.characters.create(name, raw);
      _check(current);
      return {'created': created['created'] == true, 'id': created['id']};
    }
    if (method == 'character.create') return {'created': false};
    final updated = await api.characters.update(original['id'] as String, raw);
    _check(current);
    return {'created': false, 'character': updated['character'] ?? updated};
  }

  Future<Object?> _importCharacter(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'name', 'base64'});
    final api = _nyx;
    final name = params['name'];
    final encoded = params['base64'];
    if (api == null ||
        name is! String ||
        name.isEmpty ||
        encoded is! String ||
        encoded.isEmpty) {
      throw StateError('invalid');
    }
    final bytes = _decodeBase64(encoded);
    _check(current);
    final saved = await api.characters.import(name, bytes);
    _check(current);
    return {'ok': true, ...saved};
  }

  Future<Object?> _importChat(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'name', 'content'});
    final name = params['name'];
    final content = params['content'];
    if (name is! String ||
        name.isEmpty ||
        content is! String ||
        content.isEmpty) {
      throw StateError('invalid');
    }
    if (content.length > ChatImportDraftCodec.maxFileBytes) {
      throw StateError('limit');
    }
    final bytes = utf8.encode(content);
    if (bytes.length > ChatImportDraftCodec.maxFileBytes) {
      throw StateError('limit');
    }
    final character = _session!.character;
    final fileName = name.toLowerCase().endsWith('.jsonl') ? name : '$name.jsonl';
    final resolved = await NyxImporterRegistry.instance.resolveWithLease(
      fileName,
      bytes,
      accepts: (result) => result.chat != null,
    );
    _check(current);
    if (resolved == null) throw StateError('unsupported');
    bool canSave() => current() && resolved.isCurrent();
    _check(canSave);
    final snapshot = await resolved.result.chat!.materialize(
      character,
      DateTime.now().toUtc(),
    );
    _check(canSave);
    final saved = await chat.saveDetachedSession(snapshot, isCurrent: canSave);
    if (!saved) throw StateError('save_failed');
    return {'ok': true, 'name': name};
  }

  Future<Object?> _importPreset(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'name', 'content'});
    final name = params['name'];
    final content = params['content'];
    final repository = _publicResourceOwner;
    final token = _token;
    if (name is! String ||
        name.isEmpty ||
        content is! String ||
        content.isEmpty ||
        token == null) {
      throw StateError('invalid');
    }
    _check(current);
    final catalog = await repository.load();
    _check(current);
    final preset = importStPreset(
      Uint8List.fromList(utf8.encode(content)),
      name: name,
      characterId: _session!.character.id,
    );
    final saved = await repository.addGuarded(
      preset,
      expectedRevision: catalog.revision,
      checkCurrent: () => _check(current),
    );
    return {'ok': true, 'created': true, 'revision': saved.revision};
  }

  Future<Object?> _importWorldbook(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'name', 'content'});
    final name = params['name'];
    final content = params['content'];
    final repository = _publicResourceOwner;
    if (name is! String ||
        name.isEmpty ||
        content is! String ||
        content.isEmpty) {
      throw StateError('invalid');
    }
    _check(current);
    final catalog = await repository.load();
    _check(current);
    final worldbook = importStWorldbook(
      Uint8List.fromList(utf8.encode(content)),
      name: name,
    );
    final saved = await repository.addGuarded(
      worldbook,
      expectedRevision: catalog.revision,
      checkCurrent: () => _check(current),
    );
    return {'ok': true, 'created': true, 'revision': saved.revision};
  }

  Future<Object?> _readCharacterScripts(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'type', 'scriptId'});
    if (params['type'] != 'character') throw StateError('unsupported');
    final scriptId = params['scriptId'];
    if (scriptId is! String || scriptId.isEmpty) throw StateError('invalid');
    final script = await _characterScripts.read(scriptId);
    _check(current);
    if (method == 'script.name') return script['name'] ?? '';
    if (method == 'script.info') return script['info'] ?? '';
    return script['trees'] ?? const [];
  }

  Future<Object?> _writeCharacterScripts(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'type', 'scriptId', 'trees'});
    if (params['type'] != 'character' || params['trees'] is! List) {
      throw StateError('invalid');
    }
    final scriptId = params['scriptId'];
    if (scriptId is! String || scriptId.isEmpty) throw StateError('invalid');
    final trees = [for (final item in params['trees'] as List) item];
    final saved = await _characterScripts.replace(scriptId, trees);
    _check(current);
    return {'ok': true, ...saved};
  }

  Future<Object?> _listModels(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'apiurl', 'key'});
    final api = _nyx;
    if (api == null) throw StateError('unavailable');
    final apiUrl = params['apiurl'];
    final key = params['key'];
    if (apiUrl is! String ||
        apiUrl.trim().isEmpty ||
        (key != null && key is! String)) {
      throw StateError('invalid');
    }
    _check(current);
    final models = await api.models.list(
      baseUrl: apiUrl.trim(),
      apiKey: key as String? ?? '',
    );
    _check(current);
    return [for (final model in models) model];
  }

  Future<Object?> _displayedMessage(
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'message_id'});
    final id = params['message_id'];
    if (id is! int || id < 0) throw StateError('invalid');
    final api = _nyx;
    if (api == null) throw StateError('unavailable');
    _check(current);
    final displayed = await api.display.message(id);
    _check(current);
    return displayed;
  }

  Future<Object?> _macroLike(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    ChatCardScriptHost._keys(params, const {'pattern', 'flags'});
    final pattern = params['pattern'];
    final flags = params['flags'] ?? '';
    if (pattern is! String || flags is! String) throw StateError('invalid');
    _check(current);
    // 注册与替换闭包保留在同一脚本运行时；运行时销毁时由 JS bridge 清空。
    return {
      'registered': true,
      'pattern': pattern,
      'flags': flags,
      'method': method,
    };
  }

  static Uint8List _decodeBase64(String value) {
    try {
      final bytes = base64Decode(value);
      if (base64Encode(bytes) != value) throw const FormatException();
      return Uint8List.fromList(bytes);
    } on FormatException {
      throw StateError('invalid');
    }
  }
}
