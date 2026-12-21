// 将原始导入交给活动格式注册表和真实存储，并公开当前会话的正则格式化与显示刷新。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginImports on ChatNativePluginHost {
  Future<Map<String, Object?>> importPluginRaw(
    NyxPluginAccess access,
    String name,
    List<int> bytes, {
    required NyxPluginImportKind kind,
    required NyxResourceScope scope,
    String? mimeType,
  }) async {
    _check(access);
    if (kind == NyxPluginImportKind.character) {
      final result = await importCharacter(access, name, bytes);
      return {'kind': kind.name, ...result};
    }
    if (kind == NyxPluginImportKind.chat) {
      return _importPluginChat(access, name, bytes);
    }
    return _importPluginResources(access, name, bytes, kind, scope);
  }

  Future<Map<String, Object?>> _commitPluginCharacterImport(
    CharacterRepository repository,
    CharacterImportDraft draft, {
    required bool Function() isCurrent,
    required void Function() checkCurrent,
  }) async {
    final CharacterResourceAdoption resourceIssues;
    final List<CatalogResource> formatResources;
    List<CatalogResource> nativeResources = const [];
    if (draft.card.format == CharacterCardFormat.nyxCard) {
      final native = await readNativeCharacterResources(
        draft.sourceDocument,
        draft.card.id,
      );
      checkCurrent();
      if (native.issues.worldbookLost || native.issues.regexLost) {
        throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
      }
      nativeResources = native.resources;
      resourceIssues = native.issues;
      formatResources = const [];
    } else {
      final attached = draft.formatResources;
      if (attached == null) {
        throw const CharacterImportException(CharacterImportIssue.invalidCard);
      }
      resourceIssues = attached.issues;
      formatResources = attached.resources;
    }
    final catalog = model.resources;
    final importedResources = [...draft.importedResources, ...formatResources];
    final hasResources = nativeResources.isNotEmpty || importedResources.isNotEmpty;
    if (hasResources && catalog == null) {
      throw UnsupportedError('当前会话未提供资源目录');
    }
    final characterWasAvailable = await repository.withAvailableImported(
      draft.card.id,
      (_) {},
    );
    checkCurrent();
    final createdResources = <CatalogResource>[];
    SavedCharacter? saved;
    var characterSaveStarted = false;
    try {
      if (catalog != null && hasResources) {
        await _appendPluginCharacterResources(
          catalog,
          importedResources,
          nativeResources,
          createdResources,
          checkCurrent: checkCurrent,
        );
        checkCurrent();
      }
      characterSaveStarted = true;
      saved = await repository.saveImportGuarded(draft, isCurrent: isCurrent);
      checkCurrent();
      return {
        'created': saved.added,
        'id': saved.card.id,
        'worldbookLost': resourceIssues.worldbookLost,
        'regexLost': resourceIssues.regexLost,
        'catalogResourcesLost': false,
      };
    } catch (error, stackTrace) {
      final rollbackErrors = <Object>[];
      for (final resource in createdResources.reversed) {
        try {
          await catalog!.delete(resource);
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      if (saved?.added == true ||
          (saved == null && characterSaveStarted && !characterWasAvailable)) {
        try {
          final available = await repository.withAvailableImported(
            draft.card.id,
            (_) {},
          );
          if (available) {
            await repository.deleteImportedGuarded(
              draft.card.id,
              isCurrent: () => true,
            );
          }
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      if (rollbackErrors.isNotEmpty) {
        throw StateError('角色导入失败，回滚未完成：$error；${rollbackErrors.join('；')}');
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _appendPluginCharacterResources(
    ResourceCatalogRepository catalog,
    List<CatalogResource> importedResources,
    List<CatalogResource> nativeResources,
    List<CatalogResource> createdResources, {
    required void Function() checkCurrent,
  }) async {
    final candidates = [
      for (final resource in importedResources) resource.withRevision(0),
      ...nativeResources,
    ];
    final created = await appendMissingResourcesGuarded(
      catalog,
      candidates,
      checkCurrent: checkCurrent,
      readFresh: true,
      onBeforeAppend: (current, missing) =>
          prepareCatalogAppend(current, missing, expectedRevision: current.revision),
    );
    createdResources.addAll(created);
  }

  Future<Map<String, Object?>> _importPluginChat(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  ) async {
    _require(access, 'chat.write');
    final session = model.currentSession!;
    final token = model.captureSettings()!;
    final revision = session.revision;
    if (!model.canChangeModel) throw StateError('当前会话暂时无法导入聊天');
    final document = Uint8List.fromList(bytes);
    final fileName = name.toLowerCase().endsWith('.jsonl')
        ? name
        : '$name.jsonl';
    bool Function()? importerIsCurrent;
    final draft = await const ImportCoordinator().dispatch<ChatImportDraft>(
      fileName: fileName,
      bytes: document,
      parseNative: () async {
        if (detectNyxNativeMarker(document) !=
            NyxNativeImportMarker.chatExport) {
          throw UnsupportedError('当前导入器无法识别该聊天文件');
        }
        return ChatImportDraftCodec.decodeNative(document);
      },
      accepts: (result) => result.chat != null,
      acceptsRejection: (_, _, kind) => kind == null || kind == 'chat',
      onPluginHandled: (resolved) async {
        _check(access);
        importerIsCurrent = resolved.isCurrent;
        final payload = resolved.result.chat!;
        return ChatImportDraftCodec.decode(
          payload.bytes,
          pluginId: payload.pluginId,
        );
      },
      onPluginRejected: (_) {
        _check(access);
        throw const FormatException('聊天文件格式损坏');
      },
      onUnhandledFallback: (_) {
        _check(access);
        throw UnsupportedError('当前导入器无法识别该聊天文件');
      },
    );
    _check(access);
    bool current() {
      _check(access);
      return importerIsCurrent?.call() != false &&
          identical(model.currentSession, session) &&
          model.isSettingsCurrent(token) &&
          session.revision == revision;
    }

    void check() {
      if (!current()) throw const PluginStateException(PluginStateIssue.stale);
    }

    check();
    final snapshot = await draft.materialize(session.character, DateTime.now());
    check();
    final saved = await model.importSession(
      token,
      snapshot,
      expectedRevision: revision,
      canImport: current,
      select: false,
    );
    check();
    if (!saved) throw const NyxPluginRpcException('operation_failed');
    return {
      'kind': NyxPluginImportKind.chat.name,
      'created': true,
      'sessionId': snapshot.id,
      'selected': false,
      'messageCount': snapshot.messageStream.messages.length,
    };
  }

  Future<Map<String, Object?>> _importPluginResources(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
    NyxPluginImportKind kind,
    NyxResourceScope scope,
  ) async {
    _require(access, 'resources.write');
    final repository = model.resources;
    if (repository == null) throw UnsupportedError('当前会话未提供资源目录');
    final resourceKind = switch (kind) {
      NyxPluginImportKind.preset => ResourceKind.preset,
      NyxPluginImportKind.worldbook => ResourceKind.worldbook,
      NyxPluginImportKind.regex => ResourceKind.regex,
      _ => throw ArgumentError('导入种类无效'),
    };
    final session = model.currentSession!;
    final token = model.captureSettings()!;
    final revision = session.revision;
    final selection = session.resources;
    // 原生文档和扩展返回的类型复用现有导入链；格式解释不进入通用宿主。
    final preview = await const ResourceImportFiles().inspect((
      name: name,
      bytes: Uint8List.fromList(bytes),
    ), resourceKind);
    void check() {
      _check(access);
      if (preview.isCurrent?.call() == false) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
      if (scope == NyxResourceScope.session &&
          (!model.isSettingsCurrent(token) ||
              !identical(model.currentSession, session))) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    check();
    if (preview.drafts.isEmpty) throw UnsupportedError('导入结果没有指定种类的资源');
    if (scope == NyxResourceScope.global) {
      for (var attempt = 0; attempt < 3; attempt++) {
        check();
        final catalog = await repository.read();
        check();
        final drafts = prepareImportedResourceDrafts(
          preview.drafts,
          null,
          catalog,
        );
        try {
          final saved = await repository.appendGuarded(
            drafts,
            expectedRevision: catalog.revision,
            checkCurrent: check,
          );
          check();
          if (kind == NyxPluginImportKind.preset) {
            await adoptPresetCompanionRegexScripts(
              repository,
              drafts.whereType<Preset>(),
              checkCurrent: check,
            );
            check();
          }
          return _importResourceReceipt(kind, scope, drafts, saved);
        } on ResourceCatalogException catch (error) {
          check();
          if (error.issue != ResourceCatalogIssue.conflict || attempt == 2) {
            rethrow;
          }
        }
      }
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final catalog = await _loadResources(access, selection);
    check();
    if (session.revision != revision || session.resources != selection) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final drafts = prepareImportedResourceDrafts(
      preview.drafts,
      null,
      catalog,
    );
    final previous = selection.bodyOverrides;
    final previousRevision = previous?.revision ?? 0;
    final nextRevision =
        (catalog.revision > previousRevision
            ? catalog.revision
            : previousRevision) +
        1;
    final added = [for (final draft in drafts) draft.withRevision(nextRevision)];
    final bodies = ResourceCatalogSnapshot(
      revision: nextRevision,
      presets: [...?previous?.presets, ...added.whereType<Preset>()],
      worldbooks: [...?previous?.worldbooks, ...added.whereType<Worldbook>()],
      regexRules: [...?previous?.regexRules, ...added.whereType<RegexRule>()],
    );
    ResourceCatalogMapper.validate(bodies);
    await model.commitCardResourceSelection(
      token,
      selection.withBodies(bodies),
      expectedRevision: revision,
      isCurrent: () {
        check();
        return identical(model.currentSession, session) &&
            model.isSettingsCurrent(token);
      },
    );
    check();
    _publishResourceChange();
    return _importResourceReceipt(kind, scope, drafts, bodies);
  }

  Map<String, Object?> _importResourceReceipt(
    NyxPluginImportKind kind,
    NyxResourceScope scope,
    List<CatalogResource> drafts,
    ResourceCatalogSnapshot saved,
  ) => {
    'kind': kind.name,
    'scope': scope.name,
    'created': true,
    'catalogRevision': saved.revision,
    if (scope == NyxResourceScope.session) 'sessionId': sessionId,
    'imported': [
      for (final draft in drafts)
        for (final resource in saved.resources(draft.kind))
          if (resource.id == draft.id)
            {
              'id': resource.id,
              'name': resource.name,
              'revision': resource.revision,
            },
    ],
  };

  Future<String> formatPluginDisplayedText(
    NyxPluginAccess access,
    String text, {
    required String source,
    required String destination,
    num? depth,
    String? characterName,
  }) async {
    _require(access, 'chat.read');
    _require(access, 'variables.read');
    final matcher = regexMatcher;
    if (matcher == null) throw UnsupportedError('当前会话未提供正则执行器');
    final session = model.currentSession!;
    final token = model.captureSettings()!;
    final selection = session.resources;
    void check() {
      _check(access);
      if (!model.isSettingsCurrent(token) ||
          !identical(model.currentSession, session) ||
          session.resources != selection) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    var macros = session.macros;
    if (characterName != null) {
      macros = MacroContext(
        charName: characterName,
        userName: macros.userName,
        values: macros.values,
        now: macros.now,
        random: macros.random,
        stableSeed: macros.stableSeed,
        repeatable: macros.repeatable,
      );
    }
    final rules = <RegexRule>[];
    if (selection.regexRuleIds.isNotEmpty) {
      final repository = model.resources;
      if (repository == null) throw UnsupportedError('当前会话未提供资源目录');
      final shared = await repository.read();
      check();
      final catalog = selection.effectiveCatalog(shared);
      final byId = {for (final rule in catalog.regexRules) rule.id: rule};
      for (final id in selection.regexRuleIds) {
        if (byId[id] case final rule?) rules.add(rule);
      }
    }
    final result = await RegexRewriter(
      matcher,
      order: RegexExecutionOrder.globalPresetScoped,
    ).formatRegexedString(
      text,
      rules,
      source: switch (source) {
        'user_input' => RegexPlacement.userInput,
        'ai_output' => RegexPlacement.aiOutput,
        'slash_command' => RegexPlacement.slashCommand,
        'world_info' => RegexPlacement.worldInfo,
        'reasoning' => RegexPlacement.reasoning,
        _ => throw ArgumentError('格式化来源无效'),
      },
      destination: switch (destination) {
        'display' => RegexDestination.display,
        'prompt' => RegexDestination.prompt,
        _ => throw ArgumentError('格式化目标无效'),
      },
      depth: depth,
      macros: macros,
    );
    check();
    return result;
  }

  Future<Map<String, Object?>> refreshPluginDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) async {
    _check(access);
    final owner = display;
    if (owner == null) throw UnsupportedError('当前会话未提供显示投影');
    final session = model.currentSession!;
    final token = model.captureSettings()!;
    final stream = session.messageStream;
    if (messageIndex < 0 || messageIndex >= stream.messages.length) {
      throw RangeError('messageIndex');
    }
    final record = stream.messages[messageIndex];
    final before = await readDisplayedMessage(access, messageIndex);
    _check(access);
    final refreshed = await owner.refresh(before['key']! as String);
    _check(access);
    if (!refreshed) throw UnsupportedError('该楼层当前没有显示投影');
    if (!model.isSettingsCurrent(token) ||
        !identical(model.currentSession, session) ||
        messageIndex >= session.messageStream.messages.length ||
        session.messageStream.messages[messageIndex].id != record.id) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    final result = await readDisplayedMessage(access, messageIndex);
    _check(access);
    return {...result, 'refreshed': true};
  }
}
