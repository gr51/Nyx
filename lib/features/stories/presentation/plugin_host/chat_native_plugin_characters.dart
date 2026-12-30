// 协调插件对角色列表、导入、公开文档与展示投影的访问。
part of 'chat_native_plugin_host.dart';

extension _ChatNativePluginCharacters on ChatNativePluginHost {
  Future<List<Map<String, Object?>>> _hostListCharacters(
    NyxPluginAccess access,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    if (repository is CharacterSummaryRepository) {
      final summaries = await (repository as CharacterSummaryRepository)
          .listCardSummaries();
      _check(access);
      return List.unmodifiable([
        for (final item in summaries)
          <String, Object?>{
            'id': item.id,
            'name': item.name,
            'avatarPath': item.hasPortrait
                ? 'nyx-asset://characters/${item.id}/portrait.png'
                : null,
            'documentRevision':
                '${item.documentLength}:${item.documentModifiedMicros}',
          },
      ]);
    }
    final items = await repository.loadImported();
    final documents = repository is CharacterDocumentRepository
        ? repository as CharacterDocumentRepository
        : null;
    final rows = <Map<String, Object?>>[];
    const batchSize = 4;
    for (var start = 0; start < items.length; start += batchSize) {
      final slice = items.skip(start).take(batchSize);
      rows.addAll(
        await Future.wait(
          slice.map((item) async {
            final documentStat = documents == null
                ? null
                : await documents.readCardDocumentStat(item.id);
            return <String, Object?>{
              'id': item.id,
              'name': item.name,
              'avatarPath': item.portraitPath == null
                  ? null
                  : 'nyx-asset://characters/${item.id}/portrait.png',
              'documentRevision': documentStat == null
                  ? null
                  : '${documentStat.length}:${documentStat.modifiedMicros}',
            };
          }),
        ),
      );
    }
    _check(access);
    return List.unmodifiable(rows);
  }

  Future<Map<String, Object?>> _hostGetCharacter(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    _check(access);
    if (idOrName.isEmpty || idOrName == 'current') {
      return _resourceService.readCurrentCharacter(access);
    }
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final matches = (await repository.loadImported())
        .where((item) => item.id == idOrName || item.name == idOrName)
        .toList();
    if (matches.length != 1) throw StateError('角色不存在或名称冲突');
    _check(access);
    return {
      'id': matches.single.id,
      'name': matches.single.name,
      'avatarPath': matches.single.portraitPath == null
          ? null
          : 'nyx-asset://characters/${matches.single.id}/portrait.png',
      'description': matches.single.description,
      'personality': matches.single.personality,
      'scenario': matches.single.scenario,
      'first_messages': [
        matches.single.openingMessage,
        ...matches.single.alternateGreetings,
      ],
    };
  }

  Future<Map<String, Object?>> _hostCreateCharacter(
    NyxPluginAccess access,
    String name,
    Map<String, Object?> character,
  ) {
    _require(access, 'resources.write');
    return _characterMutation(access, 'create', name, character);
  }

  Future<Map<String, Object?>> _hostUpdateCharacter(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> character,
  ) {
    _require(access, 'resources.write');
    return _characterMutation(access, 'update', idOrName, character);
  }

  Future<Map<String, Object?>> _characterMutation(
    NyxPluginAccess access,
    String method,
    String name,
    Map<String, Object?> raw,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null || name.isEmpty || name == 'current') {
      throw StateError('角色操作不可用');
    }
    final items = await repository.loadImported();
    _check(access);
    final original = items
        .where((item) => item.id == name || item.name == name)
        .toList();
    if (original.length > 1) throw StateError('角色名称冲突');
    if (method == 'create' && original.isNotEmpty) return {'created': false};
    if (method == 'update' && original.isEmpty) throw StateError('角色不存在');
    if (method == 'create') {
      final card = CharacterCard(
        id: newOpaqueId(),
        name: name,
        description: raw['description'] as String? ?? '',
        personality: raw['personality'] as String? ?? '',
        scenario: raw['scenario'] as String? ?? '',
        openingMessage:
            (raw['first_messages'] as List?)?.firstOrNull as String? ?? '',
        tags: const [],
        format: CharacterCardFormat.nyxCard,
        source: TestCharacterSource.imported,
      );
      _check(access);
      final saved = await repository.saveCardGuarded(
        card,
        isCurrent: () {
          _check(access);
          return isCurrent;
        },
      );
      _check(access);
      return {'created': saved.added, 'id': saved.card.id};
    }
    final card = original.single;
    final next = CharacterCard(
      id: card.id,
      name: raw['name'] as String? ?? card.name,
      description: raw['description'] as String? ?? card.description,
      tags: card.tags,
      openingMessage: card.openingMessage,
      alternateGreetings: card.alternateGreetings,
      personality: raw['personality'] as String? ?? card.personality,
      scenario: raw['scenario'] as String? ?? card.scenario,
      systemPrompt: card.systemPrompt,
      postHistoryInstructions: card.postHistoryInstructions,
      messageExample: card.messageExample,
      depthPrompt: card.depthPrompt,
      creatorNotes: card.creatorNotes,
      creator: card.creator,
      characterVersion: card.characterVersion,
      format: card.format,
      source: card.source,
      hasLorebook: card.hasLorebook,
      hasEmbeddedScripts: card.hasEmbeddedScripts,
      runtimeProtocol: card.runtimeProtocol,
      declaredRuntimeProtocol: card.declaredRuntimeProtocol,
      portraitPath: card.portraitPath,
      expressionSprites: card.expressionSprites,
    );
    final saved = await repository.saveCardGuarded(
      next,
      original: card,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return {'created': false, 'id': saved.card.id, 'name': saved.card.name};
  }

  Future<bool> _hostDeleteCharacter(
    NyxPluginAccess access,
    String idOrName, {
    bool deleteChats = false,
  }) async {
    _check(access);
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final items = (await repository.loadImported())
        .where((item) => item.id == idOrName || item.name == idOrName)
        .toList();
    if (items.length > 1) throw StateError('角色名称冲突');
    if (items.isEmpty) return false;
    final targetId = items.single.id;
    final sessionIds = deleteChats
        ? [
            for (final session in model.sessions)
              if (session.character.id == targetId ||
                  session.promptCharacter.id == targetId)
                session.id,
          ]
        : const <String>[];
    if (deleteChats) {
      for (final targetSessionId in sessionIds) {
        if (targetSessionId == sessionId) {
          throw StateError('无法在当前会话执行期间删除当前会话');
        }
        if (!model.canDeleteSession(targetSessionId)) {
          throw StateError('角色关联会话当前不可删除');
        }
      }
    }
    await repository.deleteImportedGuarded(
      targetId,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    if (deleteChats) {
      for (final targetSessionId in sessionIds) {
        final deleted = await model.deleteSession(targetSessionId);
        if (!deleted) {
          throw StateError('删除角色关联会话失败');
        }
      }
    }
    return true;
  }

  Future<Map<String, Object?>> _hostImportCharacter(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null || name.isEmpty) throw StateError('角色导入不可用');
    final document = Uint8List.fromList(bytes);
    bool Function()? formatIsCurrent;
    CharacterImportDraft draft = await const ImportCoordinator().dispatch(
      fileName: name,
      bytes: document,
      parseNative: () => compute(decodeNyxCharacterImport, document),
      accepts: (result) => result.character != null,
      acceptsRejection: (_, _, kind) => kind == null || kind == 'character',
      onPluginHandled: (resolved) async {
        _check(access);
        var imported = await decodePluginCharacterPayload(
          resolved.result.character,
        );
        _check(access);
        if (imported == null) {
          throw const CharacterImportException(CharacterImportIssue.invalidCard);
        }
        if (imported.card.format != CharacterCardFormat.nyxCard &&
            imported.formatResources == null) {
          throw const CharacterImportException(CharacterImportIssue.invalidCard);
        }
        final extraResources = decodePluginCatalogPayload(
          resolved.result.catalog,
        );
        imported = imported.withImportedResources([
          ...imported.importedResources,
          ...extraResources,
        ]);
        formatIsCurrent = resolved.isCurrent;
        return imported;
      },
      onPluginRejected: (_) => throw const CharacterImportException(
        CharacterImportIssue.invalidCard,
      ),
      onUnhandledFallback: (_) {
        _check(access);
        return compute(decodeNyxCharacterImport, document);
      },
    );
    _check(access);
    final draftIsCurrent = draft.importerIsCurrent;
    bool importIsCurrent() {
      _check(access);
      return formatIsCurrent?.call() != false &&
          draftIsCurrent?.call() != false;
    }

    void checkImportCurrent() {
      if (!importIsCurrent()) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    checkImportCurrent();
    draft = await prepareCharacterImportPortrait(
      draft.withImportLease(importIsCurrent),
    );
    checkImportCurrent();
    return _commitPluginCharacterImport(
      repository,
      draft,
      isCurrent: importIsCurrent,
      checkCurrent: checkImportCurrent,
    );
  }

  Future<NyxPluginCharacterDocument?> _hostReadCharacterDocument(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    _check(access);
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, idOrName);
    final bytes = await (repository as CharacterDocumentRepository)
        .readCardDocument(id);
    _check(access);
    if (bytes == null) return null;
    final content = bytes.length >= 64 * 1024
        ? await Isolate.run(() => jsonDecode(utf8.decode(bytes)))
        : jsonDecode(utf8.decode(bytes));
    _check(access);
    if (content is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    return NyxPluginCharacterDocument.decoded(
      characterId: id,
      content: content,
    );
  }

  Future<Map<String, Object?>> _hostReadCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision, {
    List<String>? fields,
  }) async {
    _check(access);
    final total = Stopwatch()..start();
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, idOrName);
    final statWatch = Stopwatch()..start();
    final stat = await (repository as CharacterDocumentRepository)
        .readCardDocumentStat(id);
    statWatch.stop();
    _check(access);
    final token = stat == null ? null : '${stat.length}:${stat.modifiedMicros}';
    if (token != null && revision == token) {
      debugPrint(
        '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=true '
        'fields=${fields?.length ?? 0} statMs=${statWatch.elapsedMilliseconds}',
      );
      return {'unchanged': true, 'revision': token};
    }
    final requestedFields = fields == null || fields.isEmpty
        ? null
        : List<String>.unmodifiable(fields);
    if (requestedFields != null &&
        repository is CharacterProjectedDocumentRepository) {
      final readWatch = Stopwatch()..start();
      final projected =
          await (repository as CharacterProjectedDocumentRepository)
              .readCardDocumentProjection(id, requestedFields);
      readWatch.stop();
      _check(access);
      if (projected == null) {
        return {'unchanged': false, 'revision': token, 'document': null};
      }
      final document = NyxPluginCharacterDocument.decoded(
        characterId: id,
        content: projected,
      );
      total.stop();
      debugPrint(
        '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=false '
        'sidecar=true fields=${requestedFields.join(",")} '
        'statMs=${statWatch.elapsedMilliseconds} readProjectMs=${readWatch.elapsedMilliseconds} '
        'totalMs=${total.elapsedMilliseconds}',
      );
      return {
        'unchanged': false,
        'revision': token,
        'document': document.toJson(),
      };
    }
    final readWatch = Stopwatch()..start();
    final bytes = await (repository as CharacterDocumentRepository)
        .readCardDocument(id);
    readWatch.stop();
    _check(access);
    if (bytes == null) {
      return {'unchanged': false, 'revision': token, 'document': null};
    }
    final decodeWatch = Stopwatch()..start();
    final Object? decoded;
    if (bytes.length >= 64 * 1024) {
      decoded = await Isolate.run(
        () => _decodeAndProjectCharacterDocument(bytes, requestedFields),
      );
    } else {
      decoded = _decodeAndProjectCharacterDocument(bytes, requestedFields);
    }
    decodeWatch.stop();
    _check(access);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    final document = NyxPluginCharacterDocument.decoded(
      characterId: id,
      content: decoded,
    );
    total.stop();
    debugPrint(
      '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=false '
      'fields=${requestedFields?.join(",") ?? "*"} rawBytes=${bytes.length} '
      'statMs=${statWatch.elapsedMilliseconds} readMs=${readWatch.elapsedMilliseconds} '
      'decodeProjectMs=${decodeWatch.elapsedMilliseconds} totalMs=${total.elapsedMilliseconds}',
    );
    return {
      'unchanged': false,
      'revision': token,
      'document': document.toJson(),
    };
  }

  Future<Map<String, Object?>> _hostReadCharacterPresentation(
    NyxPluginAccess access,
  ) async {
    _require(access, 'chat.read');
    _conversationRequire(access, 'variables.read');
    final repository = characters;
    if (repository is! CharacterNativeBlueprintRepository) {
      throw UnsupportedError('宿主未提供角色展示投影端口');
    }
    final session = model.currentSession!;
    final character = session.character;
    final settings = model.captureSettings()!;
    final revision = session.revision;
    final blueprint = character.format == CharacterCardFormat.nyxCard
        ? await (repository as CharacterNativeBlueprintRepository)
              .loadNativeBlueprint(character.id)
        : null;
    _conversationRequire(access, 'variables.read');
    if (!identical(model.currentSession, session) ||
        !identical(session.character, character) ||
        session.revision != revision ||
        !model.isSettingsCurrent(settings)) {
      throw const NyxPluginRpcException('stale_context');
    }
    return {
      'characterId': character.id,
      'revision': revision,
      'statusHud':
          blueprint
              ?.presentationFrom(ChatRuleEvaluation.projectedVariables(session))
              .values
              .toList(growable: false) ??
          const [],
    };
  }

  Future<Map<String, Object?>> _hostReplaceCharacterDocument(
    NyxPluginAccess access,
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    Uint8List? portrait,
  }) async {
    _check(access);
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, characterId);
    _check(access);
    final normalizedPortrait = portrait == null
        ? null
        : await BoundedRasterImage.normalize(portrait);
    _check(access);
    final encoded = await _encodeCharacterReplacePairAsync(content, expected);
    _check(access);
    final saved = await (repository as CharacterDocumentRepository)
        .replaceCardDocument(
          id,
          encoded.$1,
          expected: encoded.$2,
          portrait: normalizedPortrait,
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
        );
    _check(access);
    _publishResourceChange();
    return {'id': saved.card.id, 'name': saved.card.name};
  }

  Future<String> _characterDocumentId(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    if (idOrName == 'current') return model.currentSession!.character.id;
    if (idOrName.isEmpty) throw ArgumentError('角色标识不能为空');
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final items = await repository.loadImported();
    _check(access);
    final ids = items.where((item) => item.id == idOrName).toList();
    if (ids.length == 1) return ids.single.id;
    final names = items.where((item) => item.name == idOrName).toList();
    if (names.length != 1) throw StateError('角色不存在或名称冲突');
    return names.single.id;
  }
}

mixin _ChatNativePluginCharacterPortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<List<Map<String, Object?>>> listCharacters(NyxPluginAccess access) =>
      _h._hostListCharacters(access);

  Future<Map<String, Object?>> getCharacter(
    NyxPluginAccess access,
    String idOrName,
  ) => _h._hostGetCharacter(access, idOrName);

  Future<Map<String, Object?>> createCharacter(
    NyxPluginAccess access,
    String name,
    Map<String, Object?> character,
  ) => _h._hostCreateCharacter(access, name, character);

  Future<Map<String, Object?>> updateCharacter(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> character,
  ) => _h._hostUpdateCharacter(access, idOrName, character);

  Future<bool> deleteCharacter(
    NyxPluginAccess access,
    String idOrName, {
    bool deleteChats = false,
  }) => _h._hostDeleteCharacter(access, idOrName, deleteChats: deleteChats);

  Future<Map<String, Object?>> importCharacter(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  ) => _h._hostImportCharacter(access, name, bytes);

  Future<NyxPluginCharacterDocument?> readCharacterDocument(
    NyxPluginAccess access,
    String idOrName,
  ) => _h._hostReadCharacterDocument(access, idOrName);

  Future<Map<String, Object?>> readCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision, {
    List<String>? fields,
  }) => _h._hostReadCharacterDocumentVersioned(
    access,
    idOrName,
    revision,
    fields: fields,
  );

  Future<Map<String, Object?>> readCharacterPresentation(
    NyxPluginAccess access,
  ) => _h._hostReadCharacterPresentation(access);

  Future<Map<String, Object?>> replaceCharacterDocument(
    NyxPluginAccess access,
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    Uint8List? portrait,
  }) => _h._hostReplaceCharacterDocument(
    access,
    characterId,
    content,
    expected: expected,
    portrait: portrait,
  );
}
