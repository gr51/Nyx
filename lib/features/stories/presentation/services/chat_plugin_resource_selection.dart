// 协调插件对资源绑定、会话选择、默认预设与当前角色/人设/模型的读写。
part of 'chat_plugin_resource_service.dart';

extension ChatPluginResourceSelection on ChatPluginResourceService {
  Map<String, Object?> _bindingDocuments(ResourceCatalogSnapshot catalog) =>
      _bindingDocumentsFromMap(catalog.characterWorldbookBindings);

  Map<String, Object?> _bindingDocumentsFromMap(
    Map<String, CharacterWorldbookBinding> bindings,
  ) => {
    for (final entry in bindings.entries)
      entry.key: {
        'primaryId': entry.value.primaryId,
        'additionalIds': List<String>.of(entry.value.additionalIds),
      },
  };

  void _bindingRevision(int revision) {
    if (revision < 0 || revision > ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
  }

  void _worldbookBindingIds(ResourceCatalogSnapshot catalog, List<String> ids) {
    if (ids.length > ResourceCatalogSnapshot.maxWorldbooksPerBinding) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final seen = <String>{};
    for (final id in ids) {
      if (!ResourceCatalogLimits.validId(id) ||
          !seen.add(id) ||
          !catalog.worldbooks.any((book) => book.id == id)) {
        throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
      }
    }
  }

  void _characterBindingOwner(String characterId) {
    if (!ResourceCatalogLimits.validId(characterId) ||
        !(characterExists?.call(characterId) ??
            (model.currentSession?.promptCharacter.id == characterId))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
  }

  /// Shared bindings are read directly from their owner, never session lists.
  Future<Map<String, Object?>> readResourceBindings(
    NyxPluginAccess access,
  ) async {
    if (_queryRepository != null) {
      final meta = await _loadMeta(access, NyxResourceScope.global);
      return {
        'catalogRevision': meta.revision,
        'defaultWorldbookIds': List<String>.of(meta.defaultWorldbookIds),
        'characterWorldbookBindings': _bindingDocumentsFromMap(
          meta.characterWorldbookBindings,
        ),
      };
    }
    final catalog = await _catalog(access, NyxResourceScope.global);
    return {
      'catalogRevision': catalog.revision,
      'defaultWorldbookIds': List<String>.of(catalog.defaultWorldbookIds),
      'characterWorldbookBindings': _bindingDocuments(catalog),
    };
  }

  Future<int> setGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    _bindingRevision(expectedCatalogRevision);
    final copied = List<String>.of(ids);
    final catalog = await _catalog(access, NyxResourceScope.global);
    if (catalog.revision != expectedCatalogRevision) _conflict();
    _worldbookBindingIds(catalog, copied);
    final saved = await _repository.setDefaultWorldbooksGuarded(
      copied,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () => checkCurrent(access),
    );
    checkCurrent(access);
    return saved.revision;
  }

  Future<int> setCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    _bindingRevision(expectedCatalogRevision);
    _characterBindingOwner(characterId);
    final copied = List<String>.of(additionalIds);
    final catalog = await _catalog(access, NyxResourceScope.global);
    if (catalog.revision != expectedCatalogRevision) _conflict();
    _characterBindingOwner(characterId);
    _worldbookBindingIds(catalog, [?primaryId, ...copied]);
    final saved = await _repository.setCharacterWorldbooksGuarded(
      characterId,
      primaryId,
      copied,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () {
        checkCurrent(access);
        _characterBindingOwner(characterId);
      },
    );
    checkCurrent(access);
    return saved.revision;
  }

  Future<Map<String, Object?>> _svcReadResourceSelection(
    NyxPluginAccess access,
  ) async {
    if (_queryRepository != null) {
      final shared = await _loadMeta(access, NyxResourceScope.global);
      final session = model.currentSession!;
      final selection = session.resources;
      final meta = _effectiveMeta(shared, selection);
      final binding = meta.worldbookBindingForCharacter(
        session.promptCharacter.id,
        legacyPrimaryId: selection.characterWorldbookId,
      );
      final prefix = selection.usesPresetRegex
          ? selection.presetRegexPrefix(meta.defaultPresetId)
          : null;
      final companionIds = prefix == null
          ? const <String>[]
          : [
              for (final item in meta.summaries)
                if (item.kind == ResourceKind.regex &&
                    item.id.startsWith(prefix) &&
                    !selection.hiddenResourceIds.contains(item.id))
                  item.id,
              for (final rule
                  in selection.bodyOverrides?.regexRules ?? const [])
                if (rule.scriptType == RegexScriptType.preset &&
                    rule.canExecute &&
                    rule.id.startsWith(prefix) &&
                    !selection.hiddenResourceIds.contains(rule.id))
                  rule.id,
            ];
      final ruleIds = <String>{...selection.regexRuleIds, ...companionIds};
      final loaded = ruleIds.isEmpty
          ? const <CatalogResource>[]
          : await _queryRepository!.loadItems(ruleIds);
      checkCurrent(access);
      if (!identical(model.currentSession, session) ||
          session.resources != selection) {
        throw StateError('stale');
      }
      final regexCatalog = selection.effectiveCatalog(
        ResourceCatalogSnapshot(
          defaultPresetId: meta.defaultPresetId,
          regexRules: loaded.whereType<RegexRule>().toList(growable: false),
        ),
      );
      final effectiveRegexIds = selection.effectiveRegexIds(regexCatalog);
      final hasCharacterRegex = effectiveRegexIds.any(
        (id) => characterRegexRuleIndex(session.promptCharacter.id, id) != null,
      );
      return {
        'sessionId': session.id,
        'sessionRevision': session.revision,
        'catalogRevision': shared.revision,
        'characterId': session.promptCharacter.id,
        'presetMode': selection.presetMode.name,
        'presetId': selection.presetId,
        'characterWorldbookId': binding.primaryId,
        'legacyCharacterWorldbookId': selection.characterWorldbookId,
        'characterAdditionalWorldbookIds': List<String>.of(
          binding.additionalIds,
        ),
        'defaultWorldbookIds': List<String>.of(meta.defaultWorldbookIds),
        'worldbookIds': List<String>.of(selection.worldbookIds),
        'regexRuleIds': List<String>.of(effectiveRegexIds),
        'followPresetRegex': selection.followPresetRegex,
        'characterRegexEnabled': hasCharacterRegex,
        'quickPhraseIds': List<String>.of(selection.quickPhraseIds),
      };
    }
    final shared = await _catalog(access, NyxResourceScope.global);
    final session = model.currentSession!;
    final selection = session.resources;
    final catalog = selection.effectiveCatalog(shared);
    final binding = catalog.worldbookBindingForCharacter(
      session.promptCharacter.id,
      legacyPrimaryId: selection.characterWorldbookId,
    );
    final effectiveRegexIds = selection.effectiveRegexIds(catalog);
    final hasCharacterRegex = effectiveRegexIds.any(
      (id) => characterRegexRuleIndex(session.promptCharacter.id, id) != null,
    );
    return {
      'sessionId': session.id,
      'sessionRevision': session.revision,
      'catalogRevision': shared.revision,
      'characterId': session.promptCharacter.id,
      'presetMode': selection.presetMode.name,
      'presetId': selection.presetId,
      'characterWorldbookId': binding.primaryId,
      'legacyCharacterWorldbookId': selection.characterWorldbookId,
      'characterAdditionalWorldbookIds': List<String>.of(binding.additionalIds),
      'defaultWorldbookIds': List<String>.of(catalog.defaultWorldbookIds),
      'worldbookIds': List<String>.of(selection.worldbookIds),
      'regexRuleIds': List<String>.of(effectiveRegexIds),
      'followPresetRegex': selection.followPresetRegex,
      'characterRegexEnabled': hasCharacterRegex,
      'quickPhraseIds': List<String>.of(selection.quickPhraseIds),
    };
  }

  Future<void> _svcUpdateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) async {
    checkCurrent(access);
    const fields = {
      'presetMode',
      'presetId',
      'worldbookIds',
      'characterWorldbookId',
      'regexRuleIds',
      'followPresetRegex',
      'quickPhraseIds',
      'bodyOverrides',
      'hiddenResourceIds',
    };
    if (overrides.keys.any((key) => !fields.contains(key))) {
      throw ArgumentError('不支持的会话资源选择字段');
    }
    final session = model.currentSession!;
    if (session.revision != expectedSessionRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final previous = session.resources;
    var selection = previous;
    List<String> ids(Object? value) {
      if (value is! List || value.any((item) => item is! String)) {
        throw ArgumentError('资源 ID 列表无效');
      }
      return value.cast<String>();
    }

    if (overrides.containsKey('presetMode') ||
        overrides.containsKey('presetId')) {
      final rawMode = overrides['presetMode'] ?? 'selected';
      if (rawMode is! String ||
          !const {'inherit', 'none', 'selected'}.contains(rawMode)) {
        throw ArgumentError('Preset 模式无效');
      }
      final rawId = overrides.containsKey('presetId')
          ? overrides['presetId']
          : previous.presetId;
      if (rawId != null && rawId is! String) {
        throw ArgumentError('Preset ID 无效');
      }
      final mode = switch (rawMode) {
        'inherit' => ChatPresetMode.inherit,
        'none' => ChatPresetMode.none,
        _ => ChatPresetMode.selected,
      };
      if ((mode == ChatPresetMode.selected) != (rawId != null)) {
        throw ArgumentError('Preset 选择不完整');
      }
      selection = selection.withPreset(mode, rawId as String?);
    }
    if (overrides.containsKey('followPresetRegex')) {
      final enabled = overrides['followPresetRegex'];
      if (enabled is! bool) throw ArgumentError('Preset regex flag invalid');
      selection = selection.withPresetRegex(enabled);
    }
    if (overrides.containsKey('worldbookIds')) {
      selection = selection.withIds(
        ResourceKind.worldbook,
        ids(overrides['worldbookIds']),
      );
    }
    if (overrides.containsKey('characterWorldbookId')) {
      final id = overrides['characterWorldbookId'];
      if (id != null && id is! String) throw ArgumentError('Worldbook ID 无效');
      selection = selection.withCharacterWorldbook(id as String?);
    }
    if (overrides.containsKey('regexRuleIds')) {
      selection = selection.withIds(
        ResourceKind.regex,
        ids(overrides['regexRuleIds']),
      );
    }
    if (overrides.containsKey('quickPhraseIds')) {
      selection = selection.withIds(
        ResourceKind.quickPhrase,
        ids(overrides['quickPhraseIds']),
      );
    }
    if (overrides.containsKey('bodyOverrides')) {
      final raw = overrides['bodyOverrides'];
      if (raw == null) {
        selection = selection.withBodies(
          ResourceCatalogSnapshot(),
          hiddenResourceIds: overrides.containsKey('hiddenResourceIds')
              ? ids(overrides['hiddenResourceIds'])
              : previous.hiddenResourceIds,
        );
      } else if (raw is Map<String, Object?>) {
        final revision = raw['revision'];
        if (revision is! int || revision < 0) {
          throw ArgumentError('资源正文修订无效');
        }
        List<CatalogResource> decodeList(String key, NyxResourceKind kind) {
          final values = raw[key] ?? const <Object?>[];
          if (values is! List) throw ArgumentError('资源正文无效');
          return [
            for (final value in values)
              if (value is Map<String, Object?>)
                NyxPluginResourceMapper.decode(kind, value)
              else
                throw ArgumentError('资源正文无效'),
          ];
        }

        final hidden = overrides.containsKey('hiddenResourceIds')
            ? ids(overrides['hiddenResourceIds'])
            : previous.hiddenResourceIds;
        selection = selection.withBodies(
          ResourceCatalogSnapshot(
            revision: revision,
            presets: decodeList(
              'presets',
              NyxResourceKind.preset,
            ).whereType<Preset>().toList(),
            worldbooks: decodeList(
              'worldbooks',
              NyxResourceKind.worldbook,
            ).whereType<Worldbook>().toList(),
            regexRules: decodeList(
              'regexRules',
              NyxResourceKind.regex,
            ).whereType<RegexRule>().toList(),
          ),
          hiddenResourceIds: hidden,
        );
      } else {
        throw ArgumentError('资源正文无效');
      }
    } else if (overrides.containsKey('hiddenResourceIds')) {
      selection = selection.withBodies(
        selection.bodyOverrides ?? ResourceCatalogSnapshot(),
        hiddenResourceIds: ids(overrides['hiddenResourceIds']),
      );
    }
    final bodies = selection.bodyOverrides;
    if (bodies != null) ResourceCatalogMapper.validate(bodies);
    final catalog = await _repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    checkCurrent(access);
    final candidateCatalog = selection.effectiveCatalog(catalog);
    bool contains(ResourceKind kind, Iterable<String> selected) =>
        selected.every(
          (id) => candidateCatalog.resources(kind).any((item) => item.id == id),
        );
    if (!contains(ResourceKind.worldbook, selection.worldbookIds) ||
        !contains(ResourceKind.regex, selection.regexRuleIds) ||
        !contains(ResourceKind.quickPhrase, selection.quickPhraseIds) ||
        (selection.characterWorldbookId != null &&
            !candidateCatalog.worldbooks.any(
              (item) => item.id == selection.characterWorldbookId,
            )) ||
        (selection.presetId != null &&
            !candidateCatalog.presets.any(
              (item) => item.id == selection.presetId,
            ))) {
      throw StateError('会话资源选择引用了不可用的资源');
    }
    final token = model.captureSettings();
    if (token == null) throw StateError('stale');
    await _commitSession(
      access,
      selection,
      expectedRevision: expectedSessionRevision,
    );
  }

  Future<int> _svcSetDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    final catalog = await _repository.load();
    checkCurrent(access);
    if (catalog.revision != expectedCatalogRevision ||
        (id != null && !catalog.presets.any((item) => item.id == id))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final saved = await _repository.setDefaultPresetGuarded(
      id,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () => checkCurrent(access),
    );
    checkCurrent(access);
    return saved.revision;
  }

  Future<Map<String, Object?>?> _svcReadCurrentPersona(
    NyxPluginAccess access,
  ) async {
    checkCurrent(access);
    await model.refreshPersonas();
    checkCurrent(access);
    if (model.personasUnavailable) throw StateError('无法读取人设目录');
    final value = model.persona;
    if (value == null) return null;
    return {
      'id': value.id,
      'name': value.name,
      'description': value.description,
      'placement': value.placement.name,
      'depth': value.depth,
      'role': value.role.name,
      'avatarId': value.avatarId,
      'avatarPath': value.avatarId == null
          ? null
          : 'nyx-asset://personas/${value.avatarId}',
      'title': value.title,
      'lorebook': value.lorebook,
      'connections': [
        for (final item in value.connections)
          {'type': item['type'], 'id': item['id']},
      ],
      'inherited': model.currentSession!.personaId == null,
      'scope': 'session',
    };
  }

  Future<Map<String, Object?>> _svcReadCurrentCharacter(
    NyxPluginAccess access,
  ) async {
    checkCurrent(access);
    final session = model.currentSession!;
    final value = session.promptCharacter;
    final own = value.id == session.character.id;
    final overrides = session.characterOverrides;
    final depth = value.depthPrompt;
    return {
      'scope': 'session',
      'sessionId': session.id,
      'sessionRevision': session.revision,
      'id': value.id,
      'name': value.name,
      'avatarPath': value.portraitPath == null
          ? null
          : 'nyx-asset://characters/${value.id}/portrait.png',
      'description': own
          ? overrides.description ?? value.description
          : value.description,
      'personality': own
          ? overrides.personality ?? value.personality
          : value.personality,
      'scenario': own ? overrides.scenario ?? value.scenario : value.scenario,
      'first_mes': own ? session.opening : value.openingMessage,
      'alternate_greetings': List<String>.of(value.alternateGreetings),
      'system_prompt': value.systemPrompt,
      'post_history_instructions': value.postHistoryInstructions,
      'mes_example': value.messageExample,
      'creator_notes': value.creatorNotes,
      'tags': List<String>.of(value.tags),
      'creator': value.creator,
      'character_version': value.characterVersion,
      'depth_prompt': depth == null
          ? null
          : {
              'prompt': depth.prompt,
              'depth': depth.depth,
              'role': depth.role.name,
            },
      'overriddenFields': [
        if (own && overrides.description != null) 'description',
        if (own && overrides.personality != null) 'personality',
        if (own && overrides.scenario != null) 'scenario',
        if (own && session.opening != value.openingMessage) 'first_mes',
      ],
    };
  }

  Future<Map<String, Object?>?> _svcReadCurrentModel(NyxPluginAccess access) async {
    checkCurrent(access);
    final value = await model.loadNativePluginModelConfiguration();
    checkCurrent(access);
    return NyxPluginResourceMapper.model(
      value,
      inherited: model.currentSession!.modelTarget == null,
    );
  }
}
