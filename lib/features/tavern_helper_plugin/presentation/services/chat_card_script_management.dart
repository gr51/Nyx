// 将文件、安装生命周期、脚本元数据与资源绑定的旧接口映射到 Nyx 公共能力。
part of 'chat_card_script_host.dart';

extension ChatCardScriptManagement on ChatCardScriptHost {
  Future<void> prepareCompatibilityCatalogs() async {
    final api = _nyx;
    if (api == null) return;
    try {
      final entries = await api.packages.list();
      if (_current()) _packageCatalog = entries;
    } on Object {
      // 可选目录读取失败不阻止角色运行，不合成已安装记录。
    }
    try {
      final entries = await api.models.providers();
      if (_current()) _modelProviders = entries;
    } on Object {
      // 凭据与端点不进入同步目录。
    }
  }

  Future<Object?> _dispatchManagement(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    final api = _nyx;
    if (api == null) throw StateError('unavailable');
    _check(current);
    switch (method) {
      case 'file.read':
        ChatCardScriptHost._keys(params, const {'path'});
        final file = await api.files.read(_filePath(params['path']));
        _check(current);
        if (file == null) return null;
        final bytes = file['bytes'];
        if (bytes is! List<int>) throw StateError('invalid');
        return {...file, 'bytes': null, 'base64': base64Encode(bytes)};
      case 'file.write':
        ChatCardScriptHost._keys(params, const {'path', 'base64', 'mimeType'});
        final encoded = params['base64'];
        final mimeType = params['mimeType'] ?? 'application/octet-stream';
        if (encoded is! String || mimeType is! String) {
          throw StateError('invalid');
        }
        final result = await api.files.write(
          _filePath(params['path']),
          ChatCardScriptCompatibility._decodeBase64(encoded),
          mimeType: mimeType,
        );
        _check(current);
        return {'ok': true, ...result};
      case 'file.delete':
        ChatCardScriptHost._keys(params, const {'path'});
        final deleted = await api.files.delete(_filePath(params['path']));
        _check(current);
        return {'deleted': deleted};
      case 'script.info.replace':
        ChatCardScriptHost._keys(params, const {'scriptId', 'info'});
        final scriptId = params['scriptId'];
        final info = params['info'];
        if (scriptId is! String || scriptId.isEmpty || info is! String) {
          throw StateError('invalid');
        }
        final saved = await _characterScripts.setInfo(scriptId, info);
        _check(current);
        return {'ok': true, ...saved};
      case 'preset.proxy.names':
        ChatCardScriptHost._keys(params, const {});
        final providers = await api.models.providers();
        _check(current);
        _modelProviders = providers;
        return {
          'names': [for (final provider in providers) provider['name']],
        };
      case 'extension.catalog':
        ChatCardScriptHost._keys(params, const {});
        _packageCatalog = await api.packages.list();
        _check(current);
        return {'items': _packageCatalog};
      case 'extension.install':
        ChatCardScriptHost._keys(params, const {'url', 'type'});
        final url = params['url'];
        if (url is! String ||
            !const {'local', 'global'}.contains(params['type'])) {
          throw StateError('invalid');
        }
        final saved = await api.packages.install(url);
        _check(current);
        _packageCatalog = await api.packages.list();
        _check(current);
        // Nyx 的安装库跨会话共享，local/global 仅保留为旧协议输入，不虚构两份安装。
        return {'ok': true, ...saved, 'scope': 'global'};
      case 'extension.uninstall':
        ChatCardScriptHost._keys(params, const {'id'});
        final removed = await api.packages.remove(_packageId(params['id']));
        _check(current);
        _packageCatalog = await api.packages.list();
        _check(current);
        return {'ok': removed, 'removed': removed};
      case 'extension.reinstall':
      case 'extension.update':
      case 'version.frontend.update':
      case 'version.helper.update':
        ChatCardScriptHost._keys(params, const {'id'});
        final saved = await api.packages.update(
          _packageId(params['id'] ?? 'JS-Slash-Runner'),
          reinstall: method == 'extension.reinstall',
        );
        _check(current);
        _packageCatalog = await api.packages.list();
        _check(current);
        return {'ok': true, ...saved};
      case 'worldbook.global.rebind':
      case 'worldbook.character.rebind':
      case 'worldbook.character.replace':
        return _rebindWorldbooks(method, params, current);
      default:
        throw StateError('invalid');
    }
  }

  String _packageId(Object? value) {
    if (value is! String || value.isEmpty) throw StateError('invalid');
    if (const {
      'JS-Slash-Runner',
      'tavern-helper',
      'nyx.tavern-helper',
    }.contains(value)) {
      return TavernHelperPluginIds.manifestId;
    }
    return value;
  }

  static String _filePath(Object? value) {
    if (value is! String || value.isEmpty) throw StateError('invalid');
    var path = value;
    for (final prefix in ['/users/files/', 'users/files/']) {
      if (path.startsWith(prefix)) {
        path = path.substring(prefix.length);
        break;
      }
    }
    return path;
  }

  Future<Object?> _rebindWorldbooks(
    String method,
    Map<String, Object?> params,
    bool Function() current,
  ) async {
    final global = method == 'worldbook.global.rebind';
    final partial = method == 'worldbook.character.replace';
    ChatCardScriptHost._keys(
      params,
      global ? const {'names'} : const {'name', 'primary', 'additional'},
    );
    if (!global &&
        !partial &&
        (!params.containsKey('primary') || !params.containsKey('additional'))) {
      throw StateError('invalid');
    }
    final session = _session!;
    if (!global &&
        params['name'] != null &&
        params['name'] != 'current' &&
        params['name'] != session.promptCharacter.id &&
        params['name'] != session.promptCharacter.name) {
      throw StateError('unavailable');
    }
    if (_worldbookBindingInFlight || _worldbookUpdatesInFlight > 0) {
      throw StateError('busy');
    }
    _worldbookBindingInFlight = true;
    _worldbookUpdatesInFlight++;
    final observedChanges = _worldbookChangeCount;
    var refreshed = false;
    try {
      final api = _nyx!.resources;
      final selection = session.resources;
      final binding = await api.bindings();
      final catalog = await api.catalog(scope: NyxResourceScope.global);
      _check(current);
      if (session.resources != selection) throw StateError('stale');
      final revision = binding['catalogRevision'];
      final summaries = catalog['resources'];
      if (revision is! int ||
          catalog['catalogRevision'] != revision ||
          summaries is! List) {
        throw StateError('conflict');
      }
      String resolve(Object? name) {
        if (name is! String || !ChatCardWorldbookReader.isValidName(name)) {
          throw StateError('invalid');
        }
        final reader = _worldbookScopeCurrent?.call() == true
            ? _worldbookReader
            : null;
        final aliasId = reader?.bookForName(name)?.id;
        final matches = summaries
            .whereType<Map<String, Object?>>()
            .where(
              (item) =>
                  item['kind'] == 'worldbook' &&
                  (aliasId != null
                      ? item['id'] == aliasId
                      : item['id'] == name || item['name'] == name),
            )
            .toList();
        if (matches.length != 1) {
          throw StateError(matches.isEmpty ? 'unavailable' : 'conflict');
        }
        return matches.single['id'] as String;
      }

      List<String> resolveList(Object? value) {
        if (value is! List ||
            value.length > ResourceCatalogSnapshot.maxWorldbooksPerBinding) {
          throw StateError('invalid');
        }
        final ids = [for (final name in value) resolve(name)];
        if (ids.toSet().length != ids.length) throw StateError('invalid');
        return ids;
      }

      bool unchanged() => current() && session.resources == selection;
      final int saved;
      // SDK 队列与最终 owner 门禁复核同一个会话选择，不能在读名和提交间换基线。
      if (global) {
        final ids = resolveList(params['names']);
        saved = await _nyx!.runWithRequestCurrent(
          unchanged,
          () => api.setGlobalBindings(ids, expectedCatalogRevision: revision),
        );
      } else {
        final records = binding['characterWorldbookBindings'];
        if (records is! Map<String, Object?>) throw StateError('invalid');
        final raw = records[session.promptCharacter.id];
        if (raw != null && raw is! Map<String, Object?>) {
          throw StateError('invalid');
        }
        final existing = raw as Map<String, Object?>?;
        final primary = partial && !params.containsKey('primary')
            ? (existing == null
                  ? selection.characterWorldbookId
                  : existing['primaryId'] as String?)
            : params['primary'] == null
            ? null
            : resolve(params['primary']);
        final additional = partial && !params.containsKey('additional')
            ? (existing?['additionalIds'] as List? ?? const []).cast<String>()
            : resolveList(params['additional']);
        saved = await _nyx!.runWithRequestCurrent(
          unchanged,
          () => api.setCharacterBindings(
            session.promptCharacter.id,
            primaryId: primary,
            additionalIds: additional,
            expectedCatalogRevision: revision,
          ),
        );
      }
      _check(current);
      await _reloadManagedWorldbookReader(current);
      _worldbooksInvalidated = false;
      refreshed = true;
      return {
        'ok': true,
        'catalogRevision': saved,
        'snapshot': _worldbookSnapshot(),
      };
    } on ResourceCatalogException catch (failure) {
      throw StateError(switch (failure.issue) {
        ResourceCatalogIssue.conflict => 'conflict',
        ResourceCatalogIssue.invalid => 'invalid',
        ResourceCatalogIssue.tooLarge => 'limit',
        _ => 'unavailable',
      });
    } finally {
      _worldbookUpdatesInFlight--;
      _worldbookBindingInFlight = false;
      if (_worldbookChangeCount != observedChanges && !refreshed) {
        _invalidateWorldbooks(force: true);
      }
    }
  }
}
