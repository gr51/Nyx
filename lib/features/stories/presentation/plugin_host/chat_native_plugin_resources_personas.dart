// 资源目录与绑定、世界书设置、预设/角色/模型读取与人设库读写。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginResourcesPersonas on ChatNativePluginHost {
  Future<void> _checkGlobalResourceName(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    int expectedCatalogRevision, {
    String? id,
  }) async {
    _check(access);
    final label = kind == NyxResourceKind.preset ? '预设' : '世界书';
    if (expectedCatalogRevision < 0 ||
        expectedCatalogRevision > ResourceCatalogLimits.revision) {
      throw ArgumentError('$label目录修订无效');
    }
    final repository = model.resources;
    if (repository == null) throw UnsupportedError('当前聊天未提供资源目录');
    final catalog = await repository.load();
    _check(access);
    final resources = kind == NyxResourceKind.preset
        ? catalog.presets
        : catalog.worldbooks;
    final current = id == null
        ? null
        : resources.where((resource) => resource.id == id).firstOrNull;
    if (catalog.revision != expectedCatalogRevision ||
        (id != null && current == null)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final name = content.containsKey('name') ? content['name'] : current?.name;
    if (name is! String || !ResourceCatalogLimits.validStoredLabel(name)) {
      throw ArgumentError('$label名称无效');
    }
    if (resources.any((resource) => resource.id != id && resource.name == name)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
  }

  Future<Map<String, Object?>> _hostReadResourceCatalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) {
    _require(access, 'resources.read');
    return _resourceService.readResourceCatalog(access, scope);
  }

  Future<List<Map<String, Object?>>> _hostListResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) {
    _require(access, 'resources.read');
    return _resourceService.listResourceDocuments(access, kind, scope);
  }

  Future<NyxPluginResourceDocument?> _hostReadResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
  ) {
    _require(access, 'resources.read');
    return _resourceService.readResourceDocument(access, kind, id, scope);
  }

  Future<List<NyxPluginResourceDocument?>> _hostReadResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<String> ids,
    NyxResourceScope scope,
  ) {
    _require(access, 'resources.read');
    return _resourceService.readResourceDocuments(access, kind, ids, scope);
  }

  Future<NyxPluginResourceDocument> _hostCreateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) async {
    _require(access, 'resources.write');
    if (scope == NyxResourceScope.global &&
        (kind == NyxResourceKind.preset || kind == NyxResourceKind.worldbook)) {
      await _checkGlobalResourceName(
        access,
        kind,
        content,
        expectedCatalogRevision,
      );
    }
    return _resourceService.createResourceDocument(
      access,
      kind,
      content,
      scope,
      expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<NyxPluginResourceDocument> _hostUpdateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
    void Function(int committedSessionRevision)? onCommitted,
  }) async {
    _require(access, 'resources.write');
    if (scope == NyxResourceScope.global &&
        (kind == NyxResourceKind.preset || kind == NyxResourceKind.worldbook)) {
      await _checkGlobalResourceName(
        access,
        kind,
        content,
        expectedCatalogRevision,
        id: id,
      );
    }
    return _resourceService.updateResourceDocument(
      access,
      kind,
      id,
      content,
      scope,
      expectedRevision: expectedRevision,
      expectedCatalogRevision: expectedCatalogRevision,
      onCommitted: onCommitted,
    );
  }

  Future<void> _hostDeleteResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) {
    _require(access, 'resources.write');
    return _resourceService.deleteResourceDocument(
      access,
      kind,
      id,
      scope,
      expectedRevision: expectedRevision,
      expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<Map<String, Object?>> _hostReadResourceSelection(
    NyxPluginAccess access,
  ) async {
    _require(access, 'resources.read');
    final selection = await _resourceService.readResourceSelection(access);
    final worldbook = readWorldbookSettings(access);
    if (selection['sessionRevision'] != worldbook['sessionRevision']) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    return {
      ...selection,
      'worldbookSettings': worldbook['settings'],
    };
  }

  Future<void> _hostUpdateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) {
    if (overrides.containsKey('worldbookSettings')) {
      final settings = overrides['worldbookSettings'];
      if (overrides.length != 1 || settings is! Map<String, Object?>) {
        throw ArgumentError('会话世界书设置参数无效');
      }
      return setWorldbookSettings(
        access,
        settings,
        expectedSessionRevision: expectedSessionRevision,
      );
    }
    if (overrides.containsKey('regexRules')) {
      final rules = overrides['regexRules'];
      if (overrides.length != 1 ||
          rules is! List ||
          rules.any((rule) => rule is! Map<String, Object?>)) {
        throw ArgumentError('会话正则替换参数无效');
      }
      return replaceRegexRules(
        access,
        rules.cast<Map<String, Object?>>(),
        expectedRevision: expectedSessionRevision,
      );
    }
    return _resourceService.updateResourceSelection(
      access,
      overrides,
      expectedSessionRevision: expectedSessionRevision,
    );
  }

  Map<String, Object?> _hostReadWorldbookSettings(NyxPluginAccess access) {
    _require(access, 'resources.read');
    final session = model.currentSession!;
    return {
      'sessionRevision': session.revision,
      'settings': ChatWorldbookSettingsMapper.encode(session.worldbookSettings),
    };
  }

  Future<void> _hostSetWorldbookSettings(
    NyxPluginAccess access,
    Map<String, Object?> settings, {
    required int expectedSessionRevision,
  }) async {
    _require(access, 'resources.write');
    if (expectedSessionRevision < 0 ||
        expectedSessionRevision >= ResourceCatalogLimits.revision) {
      throw ArgumentError('会话世界书设置修订无效');
    }
    final value = ChatWorldbookSettingsMapper.read(settings);
    final session = model.currentSession!;
    if (session.revision != expectedSessionRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final token = model.captureSettings();
    if (token == null || token.sessionId != sessionId) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    try {
      await model.commitCardWorldbookSettings(
        token,
        value,
        expectedRevision: expectedSessionRevision,
        isCurrent: () {
          _check(access);
          return identical(model.currentSession, session) &&
              model.isSettingsCurrent(token);
        },
      );
    } on StateError {
      _check(access);
      if (session.revision != expectedSessionRevision) {
        throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
      }
      rethrow;
    }
    _check(access);
    _publishResourceChange();
  }

  Future<int> _hostSetDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  }) {
    _require(access, 'resources.write');
    return _resourceService.setDefaultPreset(
      access,
      id,
      expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<Map<String, Object?>> _hostReadResourceBindings(NyxPluginAccess access) {
    _require(access, 'resources.read');
    return _resourceService.readResourceBindings(access);
  }

  Future<int> _hostSetGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  }) {
    _require(access, 'resources.write');
    return _resourceService.setGlobalResourceBindings(
      access,
      ids,
      expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<int> _hostSetCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  }) {
    _require(access, 'resources.write');
    return _resourceService.setCharacterResourceBindings(
      access,
      characterId,
      primaryId,
      additionalIds,
      expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<Map<String, Object?>> _hostReplaceResourceCollection(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<Map<String, Object?>> items,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) {
    _require(access, 'resources.write');
    return _resourceService.replaceResourceCollection(
      access, kind, items, scope, expectedCatalogRevision: expectedCatalogRevision,
    );
  }

  Future<NyxPluginResourceDocument?> _hostReadCurrentPreset(
    NyxPluginAccess access,
  ) {
    _require(access, 'resources.read');
    return _resourceService.readCurrentPreset(access);
  }
  Future<Map<String, Object?>?> _hostReadCurrentPersona(
    NyxPluginAccess access,
  ) async {
    _check(access);
    final session = model.currentSession!;
    await model.refreshPersonas();
    _check(access);
    if (model.personasUnavailable) throw StateError('无法读取人设目录');
    return _personaDto(
      model.persona,
      scope: 'session',
      inherited: session.personaId == null,
    );
  }

  Future<Map<String, Object?>> _hostReadPersonaCatalog(
    NyxPluginAccess access,
  ) async {
    _require(access, 'resources.read');
    final library = await _readPersonaLibrary(access);
    return {
      'revision': library.revision,
      'defaultPersonaId': library.defaultPersonaId,
      'items': [
        for (final persona in library.personas)
          _personaDto(
            persona,
            scope: 'global',
            isDefault: library.defaultPersonaId == persona.id,
          )!,
      ],
    };
  }

  Future<List<Map<String, Object?>>> _hostListPersonas(
    NyxPluginAccess access,
    NyxPersonaScope scope,
  ) async {
    _require(access, 'resources.read');
    final library = await _readPersonaLibrary(access);
    return List.unmodifiable([
      for (final persona in library.personas)
        _personaDto(
          persona,
          scope: scope.name,
          isDefault: library.defaultPersonaId == persona.id,
        )!,
    ]);
  }

  Future<Map<String, Object?>?> _hostGetPersona(
    NyxPluginAccess access,
    String idOrName, {
    required NyxPersonaScope scope,
  }) async {
    _require(access, 'resources.read');
    final library = await _readPersonaLibrary(access);
    final persona = _resolvePersona(library, idOrName);
    return _personaDto(
      persona,
      scope: scope.name,
      isDefault: library.defaultPersonaId == persona.id,
    );
  }

  Future<PersonaLibrary> _readPersonaLibrary(NyxPluginAccess access) async {
    _check(access);
    // 工坊与其他会话也可写共享目录，公开目录读取不能只复用旧的会话缓存。
    await model.refreshPersonas();
    _check(access);
    if (model.personasUnavailable || model.personaRepository == null) {
      throw StateError('无法读取人设目录');
    }
    return model.personaLibrary;
  }

  Persona _resolvePersona(PersonaLibrary library, String idOrName) {
    final matches = library.personas
        .where((item) => item.id == idOrName || item.name == idOrName)
        .toList();
    if (matches.length != 1) {
      throw StateError(matches.isEmpty ? '人设不存在' : '人设名称冲突');
    }
    return matches.single;
  }

  Map<String, Object?>? _personaDto(
    Persona? persona, {
    required String scope,
    bool inherited = false,
    bool isDefault = false,
  }) => persona == null
      ? null
      : {
          'id': persona.id,
          'name': persona.name,
          'description': persona.description,
          'placement': persona.placement.name,
          'depth': persona.depth,
          'role': persona.role.name,
          'avatarId': persona.avatarId,
          'avatarPath': persona.avatarId == null
              ? null
              : 'nyx-asset://personas/${persona.avatarId}',
          'title': persona.title,
          'lorebook': persona.lorebook,
          'connections': [
            for (final item in persona.connections)
              {'type': item['type'], 'id': item['id']},
          ],
          'scope': scope,
          'inherited': inherited,
          'isDefault': isDefault,
        };

  Persona _personaFromDto(
    Map<String, Object?> raw, {
    String? id,
    Persona? fallback,
  }) {
    final name = raw['name'] as String? ?? fallback?.name ?? '';
    final description =
        raw['description'] as String? ?? fallback?.description ?? '';
    final placementName =
        raw['placement'] as String? ??
        fallback?.placement.name ??
        PersonaPlacement.inPrompt.name;
    final roleName =
        raw['role'] as String? ?? fallback?.role.name ?? PromptRole.system.name;
    final placement = PersonaPlacement.values
        .where((value) => value.name == placementName)
        .firstOrNull;
    final role = PromptRole.values
        .where((value) => value.name == roleName)
        .firstOrNull;
    final depth =
        raw['depth'] as int? ?? fallback?.depth ?? Persona.defaultDepth;
    final avatarId = raw.containsKey('avatarId')
        ? raw['avatarId'] as String?
        : fallback?.avatarId;
    final title = raw.containsKey('title')
        ? (raw['title'] as String? ?? '')
        : (fallback?.title ?? '');
    final lorebook = raw.containsKey('lorebook')
        ? raw['lorebook'] as String?
        : fallback?.lorebook;
    final List<Map<String, String>> connections;
    if (raw.containsKey('connections')) {
      final rawList = raw['connections'];
      if (rawList is! List) throw ArgumentError('connections 无效');
      connections = List.unmodifiable([
        for (final item in rawList)
          if (item is Map &&
              item['type'] is String &&
              item['id'] is String &&
              item.length == 2)
            Map<String, String>.unmodifiable({
              'type': item['type'] as String,
              'id': item['id'] as String,
            })
          else
            throw ArgumentError('connections 项无效'),
      ]);
    } else {
      connections = fallback?.connections ?? const [];
    }
    final persona = Persona(
      id: id ?? fallback!.id,
      name: name,
      description: description,
      placement: placement ?? (throw ArgumentError('placement 无效')),
      depth: depth,
      role: role ?? (throw ArgumentError('role 无效')),
      avatarId: avatarId,
      title: title,
      lorebook: lorebook,
      connections: connections,
    );
    if (!PersonaLimits.valid(persona)) throw ArgumentError('人设字段无效');
    return persona;
  }

  Future<PersonaLibrary> _savePersonaLibrary(
    NyxPluginAccess access,
    PersonaLibrary library, {
    int? expectedRevision,
  }) async {
    if (expectedRevision != null && library.revision != expectedRevision) {
      throw StateError('人设目录已变化，请重新读取');
    }
    final saved = await model.savePersonaLibrary(
      library,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return saved;
  }

  Future<Map<String, Object?>> _hostCreatePersona(
    NyxPluginAccess access,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) async {
    _require(access, 'resources.write');
    final library = await _readPersonaLibrary(access);
    if (library.personas.length >= PersonaLimits.personas) {
      throw StateError('人设数量已达上限');
    }
    final persona = _personaFromDto(raw, id: newOpaqueId());
    if (library.personas.any((item) => item.name == persona.name)) {
      throw StateError('人设名称已存在');
    }
    var next = library.withPersona(persona);
    if (raw['isDefault'] == true || library.personas.isEmpty) {
      next = next.withDefault(persona.id);
    }
    final saved = await _savePersonaLibrary(
      access,
      next,
      expectedRevision: expectedRevision,
    );
    return _personaDto(
      persona,
      scope: 'global',
      isDefault: saved.defaultPersonaId == persona.id,
    )!;
  }

  Future<Map<String, Object?>> _hostUpdatePersona(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) async {
    _require(access, 'resources.write');
    final library = await _readPersonaLibrary(access);
    final existing = _resolvePersona(library, idOrName);
    final persona = _personaFromDto(raw, fallback: existing);
    if (library.personas.any(
      (item) => item.id != existing.id && item.name == persona.name,
    )) {
      throw StateError('人设名称已存在');
    }
    var next = library.withPersona(persona);
    if (raw['isDefault'] == true) next = next.withDefault(persona.id);
    final saved = await _savePersonaLibrary(
      access,
      next,
      expectedRevision: expectedRevision,
    );
    return _personaDto(
      persona,
      scope: 'global',
      isDefault: saved.defaultPersonaId == persona.id,
    )!;
  }

  Future<bool> _hostDeletePersona(
    NyxPluginAccess access,
    String idOrName, {
    int? expectedRevision,
  }) async {
    _require(access, 'resources.write');
    final library = await _readPersonaLibrary(access);
    final persona = _resolvePersona(library, idOrName);
    await _savePersonaLibrary(
      access,
      library.without(persona.id),
      expectedRevision: expectedRevision,
    );
    return true;
  }

  Future<Map<String, Object?>?> _hostSetDefaultPersona(
    NyxPluginAccess access,
    String? idOrName, {
    int? expectedRevision,
  }) async {
    _check(access);
    final library = await _readPersonaLibrary(access);
    final persona = idOrName == null
        ? null
        : _resolvePersona(library, idOrName);
    final saved = await _savePersonaLibrary(
      access,
      library.withDefault(persona?.id),
      expectedRevision: expectedRevision,
    );
    return _personaDto(saved.defaultPersona, scope: 'global', isDefault: true);
  }

  Future<Map<String, Object?>?> _hostSetSessionPersona(
    NyxPluginAccess access,
    String? idOrName,
  ) async {
    _check(access);
    final library = await _readPersonaLibrary(access);
    final persona = idOrName == null
        ? null
        : _resolvePersona(library, idOrName);
    final saved = await model.saveSessionPersonaGuarded(
      persona?.id,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    if (!saved) throw StateError('无法保存当前会话人设');
    _check(access);
    return _personaDto(
      persona ?? model.persona,
      scope: 'session',
      inherited: persona == null,
    );
  }

  Future<String> _hostImportPersonaAvatar(
    NyxPluginAccess access,
    Uint8List bytes,
  ) async {
    _check(access);
    if (bytes.isEmpty) throw ArgumentError('头像字节不能为空');
    final avatarId = await _personaAvatars.importImage(bytes);
    _check(access);
    return avatarId;
  }

  Future<Map<String, Object?>?> _hostReadCurrentModel(NyxPluginAccess access) =>
      _resourceService.readCurrentModel(access);
  Future<Map<String, Object?>> _hostReadCurrentCharacter(
    NyxPluginAccess access,
  ) => _resourceService.readCurrentCharacter(access);
}

mixin _ChatNativePluginResourcePersonaPortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<Map<String, Object?>> readResourceCatalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) => _h._hostReadResourceCatalog(access, scope);

  Future<List<Map<String, Object?>>> listResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) => _h._hostListResourceDocuments(access, kind, scope);

  Future<NyxPluginResourceDocument?> readResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
  ) => _h._hostReadResourceDocument(access, kind, id, scope);

  Future<List<NyxPluginResourceDocument?>> readResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<String> ids,
    NyxResourceScope scope,
  ) => _h._hostReadResourceDocuments(access, kind, ids, scope);

  Future<NyxPluginResourceDocument> createResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) => _h._hostCreateResourceDocument(
    access,
    kind,
    content,
    scope,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<NyxPluginResourceDocument> updateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
    void Function(int committedSessionRevision)? onCommitted,
  }) => _h._hostUpdateResourceDocument(
    access,
    kind,
    id,
    content,
    scope,
    expectedRevision: expectedRevision,
    expectedCatalogRevision: expectedCatalogRevision,
    onCommitted: onCommitted,
  );

  Future<void> deleteResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) => _h._hostDeleteResourceDocument(
    access,
    kind,
    id,
    scope,
    expectedRevision: expectedRevision,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<Map<String, Object?>> readResourceSelection(NyxPluginAccess access) =>
      _h._hostReadResourceSelection(access);

  Future<void> updateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) => _h._hostUpdateResourceSelection(
    access,
    overrides,
    expectedSessionRevision: expectedSessionRevision,
  );

  Map<String, Object?> readWorldbookSettings(NyxPluginAccess access) =>
      _h._hostReadWorldbookSettings(access);

  Future<void> setWorldbookSettings(
    NyxPluginAccess access,
    Map<String, Object?> settings, {
    required int expectedSessionRevision,
  }) => _h._hostSetWorldbookSettings(
    access,
    settings,
    expectedSessionRevision: expectedSessionRevision,
  );

  Future<int> setDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  }) => _h._hostSetDefaultPreset(
    access,
    id,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<Map<String, Object?>> readResourceBindings(NyxPluginAccess access) =>
      _h._hostReadResourceBindings(access);

  Future<int> setGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  }) => _h._hostSetGlobalResourceBindings(
    access,
    ids,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<int> setCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  }) => _h._hostSetCharacterResourceBindings(
    access,
    characterId,
    primaryId,
    additionalIds,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<Map<String, Object?>> replaceResourceCollection(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<Map<String, Object?>> items,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) => _h._hostReplaceResourceCollection(
    access,
    kind,
    items,
    scope,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  Future<NyxPluginResourceDocument?> readCurrentPreset(
    NyxPluginAccess access,
  ) => _h._hostReadCurrentPreset(access);

  Future<Map<String, Object?>?> readCurrentPersona(NyxPluginAccess access) =>
      _h._hostReadCurrentPersona(access);

  Future<Map<String, Object?>> readPersonaCatalog(NyxPluginAccess access) =>
      _h._hostReadPersonaCatalog(access);

  Future<List<Map<String, Object?>>> listPersonas(
    NyxPluginAccess access,
    NyxPersonaScope scope,
  ) => _h._hostListPersonas(access, scope);

  Future<Map<String, Object?>?> getPersona(
    NyxPluginAccess access,
    String idOrName, {
    required NyxPersonaScope scope,
  }) => _h._hostGetPersona(access, idOrName, scope: scope);

  Future<Map<String, Object?>> createPersona(
    NyxPluginAccess access,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) => _h._hostCreatePersona(access, raw, expectedRevision: expectedRevision);

  Future<Map<String, Object?>> updatePersona(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) => _h._hostUpdatePersona(
    access,
    idOrName,
    raw,
    expectedRevision: expectedRevision,
  );

  Future<bool> deletePersona(
    NyxPluginAccess access,
    String idOrName, {
    int? expectedRevision,
  }) => _h._hostDeletePersona(
    access,
    idOrName,
    expectedRevision: expectedRevision,
  );

  Future<Map<String, Object?>?> setDefaultPersona(
    NyxPluginAccess access,
    String? idOrName, {
    int? expectedRevision,
  }) => _h._hostSetDefaultPersona(
    access,
    idOrName,
    expectedRevision: expectedRevision,
  );

  Future<Map<String, Object?>?> setSessionPersona(
    NyxPluginAccess access,
    String? idOrName,
  ) => _h._hostSetSessionPersona(access, idOrName);

  Future<String> importPersonaAvatar(NyxPluginAccess access, Uint8List bytes) =>
      _h._hostImportPersonaAvatar(access, bytes);

  Future<Map<String, Object?>?> readCurrentModel(NyxPluginAccess access) =>
      _h._hostReadCurrentModel(access);

  Future<Map<String, Object?>> readCurrentCharacter(NyxPluginAccess access) =>
      _h._hostReadCurrentCharacter(access);
}
