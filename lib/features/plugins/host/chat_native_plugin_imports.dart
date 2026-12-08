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
    final native = await readNativeCharacterResources(
      draft.sourceDocument,
      draft.card.id,
    );
    checkCurrent();
    if (native.issues.worldbookLost || native.issues.regexLost) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    final catalog = model.resources;
    final hasResources =
        native.resources.isNotEmpty || draft.importedResources.isNotEmpty;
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
          draft.importedResources,
          native.resources,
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
        'worldbookLost': false,
        'regexLost': false,
        'catalogResourcesLost': false,
      };
    } catch (error, stackTrace) {
      final rollbackErrors = <Object>[];
      if (saved?.added == true ||
          (saved == null && characterSaveStarted && !characterWasAvailable)) {
        try {
          final available = await repository.withAvailableImported(
            draft.card.id,
            (_) {},
          );
          if (available) await repository.deleteImported(draft.card.id);
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      for (final resource in createdResources.reversed) {
        try {
          await catalog!.delete(resource);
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
    var current = await catalog.read();
    checkCurrent();
    final imported = importedResources.isEmpty
        ? const <CatalogResource>[]
        : prepareSmartImportResourceDrafts(
            [
              for (final resource in importedResources)
                resource.withRevision(1),
            ],
            null,
            current,
          );
    for (var attempt = 0; attempt < 3; attempt++) {
      checkCurrent();
      final existing = {
        for (final kind in ResourceKind.values)
          for (final resource in current.resources(kind))
            resource.id: resource.kind,
      };
      final drafts = <CatalogResource>[...imported];
      for (final resource in nativeResources) {
        final kind = existing[resource.id];
        if (kind == null) {
          drafts.add(resource);
        } else if (kind != resource.kind) {
          throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
        }
      }
      if (drafts.isEmpty) return;
      prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
      try {
        final saved = await catalog.appendGuarded(
          drafts,
          expectedRevision: current.revision,
          checkCurrent: checkCurrent,
        );
        createdResources.addAll([
          for (final draft in drafts)
            for (final resource in saved.resources(draft.kind))
              if (resource.id == draft.id) resource,
        ]);
        checkCurrent();
        return;
      } on ResourceCatalogException catch (error) {
        checkCurrent();
        if (error.issue != ResourceCatalogIssue.conflict || attempt == 2) {
          rethrow;
        }
        current = await catalog.read();
        checkCurrent();
      }
    }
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
    ChatImportDraft draft;
    bool Function()? importerIsCurrent;
    if (probeSmartJson(document).format == ChatExportDocument.nativeFormat) {
      draft = await ChatImportDraftCodec.decodeNative(document);
    } else {
      final fileName = name.toLowerCase().endsWith('.jsonl')
          ? name
          : '$name.jsonl';
      final resolved = await NyxImporterRegistry.instance.resolveWithLease(
        fileName,
        document,
        accepts: (result) => result.chat != null,
      );
      _check(access);
      if (resolved == null) throw UnsupportedError('当前导入器无法识别该聊天文件');
      draft = resolved.result.chat!;
      importerIsCurrent = resolved.isCurrent;
    }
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
        final drafts = prepareSmartImportResourceDrafts(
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
    final drafts = prepareSmartImportResourceDrafts(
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
    ).formatAsTavernRegexedString(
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
