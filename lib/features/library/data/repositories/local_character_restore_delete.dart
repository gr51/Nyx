part of 'local_character_repository.dart';

extension _LocalCharacterRestoreDelete on LocalCharacterRepository {
  Future<SavedCharacter> _restoreCard(
    String id,
    Uint8List sourceDocument, {
    Uint8List? portraitBytes,
    Map<String, Uint8List> offlineAssets = const {},
    Map<String, List<int>> nativeScriptFiles = const {},
  }) async {
    if (!_validId(id)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    final snapshot = Uint8List.fromList(sourceDocument);
    final portrait = portraitBytes == null
        ? null
        : Uint8List.fromList(portraitBytes);
    final assets = {
      for (final entry in offlineAssets.entries)
        entry.key: Uint8List.fromList(entry.value),
    };
    final scripts = {
      for (final entry in nativeScriptFiles.entries)
        entry.key: Uint8List.fromList(entry.value),
    };
    if (portrait != null &&
        !isStaticCharacterOfflineImage(LocalCharacterRepository._portraitFileName, portrait)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    if (assets.isNotEmpty) {
      try {
        CharacterOfflineAssetDocument.encode(assets, snapshot);
      } on FormatException {
        throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
      }
    }
    try {
      CharacterNativeScriptDocument.encode(scripts, snapshot);
    } on NyxCardScriptLimitException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on FormatException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    final card = await _decodeCharacterDocumentAsync(snapshot, id);
    // 本地身份由仓储参数绑定；根 id 是作者文档的一部分，参与完整比较。
    final expected = _restoreJson(snapshot);
    if (!_validRestoreIdentity(expected, id)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    try {
      return await _exclusive(id, (directory) async {
        if (await _type(directory) == FileSystemEntityType.notFound) {
          return _restoreMissingCard(
            directory,
            card,
            snapshot,
            portrait,
            assets,
            scripts,
          );
        }
        final state = await _removalState(directory);
        final source = await _readRequiredSource(directory);
        final current = await _decodeCharacterDocumentAsync(source, id);
        if (!_sameRestoreDocument(expected, _restoreJson(source), id)) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        final removed = state?.single == 49;
        if (removed) {
          // 缺失记录重建可使用回收站素材快照；现存素材优先保留并只补缺项。
          await _persistOfflineAssets(
            directory,
            source,
            assets,
            backfill: true,
          );
          await _persistNativeScriptFiles(
            directory,
            source,
            scripts,
            backfill: true,
          );
          if (portrait != null &&
              await FileSystemEntity.type(
                    _portrait(directory).path,
                    followLinks: false,
                  ) ==
                  FileSystemEntityType.notFound) {
            await _portrait(directory).writeAsBytes(portrait, flush: true);
          }
        }
        // 返回值所需的异步读取也在最终 CAS 前完成，成功后不再准备角色数据。
        final result = await _withPortrait(current, directory);
        if (removed) {
          await _restoreVisibility(directory, source, state);
        } else {
          await _checkRestoreSource(directory, source, state);
        }
        return (card: result, added: removed);
      });
    } on DocumentConflictException {
      throw const CharacterSaveException(CharacterSaveIssue.conflict);
    }
  }

  // 准备工作完成后重新核对整份源字节及删除状态，拒绝过期快照发布。
  Future<void> _checkRestoreSource(
    Directory directory,
    Uint8List source,
    Uint8List? state,
  ) async {
    final currentState = await _removalState(directory);
    if (state == null
        ? currentState != null
        : !LocalCharacterRepository._sameDocumentBytes(currentState, state)) {
      throw const DocumentConflictException();
    }
    if (!LocalCharacterRepository._sameDocumentBytes(
      await _storage(directory).read(),
      source,
    )) {
      throw const DocumentConflictException();
    }
  }

  Future<void> _restoreVisibility(
    Directory directory,
    Uint8List source,
    Uint8List? state,
  ) async {
    final staging = await directory.createTemp('.restore-visibility-');
    try {
      final pending = File.fromUri(staging.uri.resolve(LocalCharacterRepository.removalFileName));
      await pending.writeAsBytes(const [48], flush: true);
      await _checkDirectory(await _root());
      await _checkDirectory(directory);
      await _checkDirectory(staging);
      if (await FileSystemEntity.type(pending.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FileSystemException('Invalid staged removal state');
      }
      // 角色锁内最后一次异步读取即为完整文档比对，随后直接提交重命名。
      await _checkRestoreSource(directory, source, state);
      await pending.rename(
        File.fromUri(directory.uri.resolve(LocalCharacterRepository.removalFileName)).path,
      );
    } finally {
      if (await _type(staging) == FileSystemEntityType.directory) {
        await staging.delete(recursive: true);
      }
    }
  }

  Future<SavedCharacter> _restoreMissingCard(
    Directory directory,
    CharacterCard card,
    Uint8List snapshot,
    Uint8List? portrait,
    Map<String, Uint8List> assets,
    Map<String, Uint8List> scripts,
  ) async {
    final restoredPortrait =
        portrait ??
        (LocalCharacterRepository._importId.stringMatch(card.id) == card.id
            ? decodeCharacterFile(snapshot).portraitBytes
            : null);
    final root = await _root();
    final staging = await root.createTemp('.restore-');
    try {
      await _storage(staging).replace(
        expected: null,
        // 缺失记录是新的变量所有者，旧快照的代次和操作回执不得复活。
        next: CharacterVariableDocument.prepareImport(
          CharacterVariableDocument.fenceForRemoval(snapshot, card.id),
          card.id,
        ),
      );
      if (restoredPortrait != null) {
        await _portrait(staging).writeAsBytes(restoredPortrait, flush: true);
      }
      if (assets.isNotEmpty) {
        await _persistOfflineAssets(staging, snapshot, assets);
      }
      if (scripts.isNotEmpty) {
        await _persistNativeScriptFiles(staging, snapshot, scripts);
      }
      await _checkDirectory(root);
      await _checkDirectory(staging);
      if (await _type(directory) != FileSystemEntityType.notFound) {
        throw const CharacterSaveException(CharacterSaveIssue.conflict);
      }
      await staging.rename(directory.path);
    } finally {
      if (await _type(staging) == FileSystemEntityType.directory) {
        await staging.delete(recursive: true);
      }
    }
    return (
      card: restoredPortrait == null
          ? card
          : card.withPortraitPath(_portrait(directory).path),
      added: true,
    );
  }

  static Map<String, dynamic> _restoreJson(Uint8List source) =>
      jsonDecode(utf8.decode(source)) as Map<String, dynamic>;

  static bool _sameRestoreDocument(
    Map<String, dynamic> expected,
    Map<String, dynamic> actual,
    String characterId,
  ) =>
      _validRestoreIdentity(actual, characterId) &&
      _sameRestoreJson(
        _restoreComparisonDocument(
          expected,
          actual,
          legacyCharacterId: characterId,
        ),
        _restoreComparisonDocument(
          actual,
          expected,
          legacyCharacterId: characterId,
        ),
      );

  static Map<String, dynamic>? _restoreMetadata(Map<String, dynamic> document) {
    final extensions = characterDocumentFields(document)['extensions'];
    if (extensions is! Map<String, dynamic>) return null;
    final metadata = extensions[CharacterVariableDocument.metadataKey];
    return metadata is Map<String, dynamic> ? metadata : null;
  }

  static bool _validRestoreIdentity(
    Map<String, dynamic> document,
    String characterId,
  ) {
    final extensions = characterDocumentFields(document)['extensions'];
    if (extensions is! Map<String, dynamic> ||
        !extensions.containsKey(CharacterVariableDocument.metadataKey)) {
      return true;
    }
    final metadata = extensions[CharacterVariableDocument.metadataKey];
    // 旧文档未建立变量围栏时，与变量解码器保持相同的空状态定义。
    if (metadata == null || (metadata is Map && metadata.isEmpty)) return true;
    if (metadata is! Map<String, dynamic>) return false;
    final revision = metadata['revision'];
    return metadata['version'] is int &&
        metadata['version'] == 1 &&
        metadata['ownerId'] == characterId &&
        revision is int &&
        revision >= 0 &&
        revision <= VariableSnapshot.maxRevision;
  }

  // 从完整信封创建比较副本；删除及重建仅可改变代次与操作回执。
  // 身份及修订保留在新快照中；缺少围栏的旧快照只兼容 revision=0。
  static Map<String, dynamic> _restoreComparisonDocument(
    Map<String, dynamic> document,
    Map<String, dynamic> otherDocument, {
    String? legacyCharacterId,
  }) {
    final fields = characterDocumentFields(document);
    final extensions = fields['extensions'];
    if (extensions is! Map<String, dynamic> ||
        !extensions.containsKey(CharacterVariableDocument.metadataKey)) {
      return document;
    }
    final metadata = extensions[CharacterVariableDocument.metadataKey];
    if (metadata is! Map<String, dynamic>) return document;
    final comparisonMetadata = Map<String, dynamic>.of(metadata);
    comparisonMetadata.remove('generation');
    comparisonMetadata.remove('receipts');
    final otherMetadata = _restoreMetadata(otherDocument);
    if (legacyCharacterId != null &&
        comparisonMetadata['ownerId'] == legacyCharacterId &&
        comparisonMetadata['revision'] == 0 &&
        (otherMetadata == null || otherMetadata.isEmpty)) {
      comparisonMetadata.remove('version');
      comparisonMetadata.remove('ownerId');
      comparisonMetadata.remove('revision');
    }
    final otherFields = characterDocumentFields(otherDocument);
    final comparisonFields = Map<String, dynamic>.of(fields);
    final comparisonExtensions = Map<String, dynamic>.of(extensions);
    if (comparisonMetadata.isEmpty) {
      comparisonExtensions.remove(CharacterVariableDocument.metadataKey);
    } else {
      comparisonExtensions[CharacterVariableDocument.metadataKey] =
          comparisonMetadata;
    }
    comparisonFields['extensions'] = comparisonExtensions;
    if (comparisonExtensions.isEmpty && otherFields['extensions'] == null) {
      if (otherFields.containsKey('extensions')) {
        comparisonFields['extensions'] = null;
      } else {
        comparisonFields.remove('extensions');
      }
    }
    if (identical(fields, document)) return comparisonFields;
    // 不让根层镜像、未知 data/card 字段或其他信封成员被正文投影覆盖。
    return {
      ...document,
      if (document['format'] == 'nyxcard')
        'card': comparisonFields
      else
        'data': comparisonFields,
    };
  }

  static bool _sameRestoreJson(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every(
            (key) => b.containsKey(key) && _sameRestoreJson(a[key], b[key]),
          );
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          a.indexed.every((entry) => _sameRestoreJson(entry.$2, b[entry.$1]));
    }
    return a == b;
  }

  Future<Uint8List?> _removalState(Directory directory) async {
    final bytes = await _removalFile(directory).read();
    if (bytes != null &&
        (bytes.length != 1 || (bytes.single != 48 && bytes.single != 49))) {
      throw const FormatException('Invalid character removal state');
    }
    return bytes;
  }

  Future<void> _deleteImportedPublic(String id) async {
    await _deleteImported(id);
    unawaited(_deleteCharacterSessions(id));
  }

  Future<void> _deleteCharacterSessions(String characterId) async {
    try {
      final sessions = LocalChatSessionRepository(
        documentsDirectory: _documentsDirectory,
        trashRepository: trashRepository,
      );
      final loaded = await sessions.loadAll();
      final matching = loaded.sessions
          .where((snapshot) => snapshot.character.id == characterId)
          .map(ChatSession.fromSnapshot)
          .toList();
      final pluginStates = LocalPluginSessionStateRepository(
        directoryProvider: _documentsDirectory,
      );
      final memories = LocalMemoryRepository(
        documentFactory: (fileName, maxBytes) => AtomicDocumentFile(
          fileName: fileName,
          maxBytes: maxBytes,
          documentsDirectory: _documentsDirectory,
        ),
      );
      await Future.wait<void>([
        for (final session in matching) ...[
          sessions.delete(
            session.snapshot(),
            savedRevision: session.savedRevision,
          ),
          memories.deleteSessionMemory(session.id),
        ],
        memories.deleteCharacterMemory(characterId),
        pluginStates.deleteForSessions({
          for (final session in matching) session.id,
        }),
      ]);
      final root = await _documentsDirectory();
      final vectorFile = File.fromUri(
        root.uri.resolve(SqliteMemoryVectorRepository.defaultFileName),
      );
      if (await vectorFile.exists()) {
        final vectors = SqliteMemoryVectorRepository(
          documentsDirectory: _documentsDirectory,
        );
        try {
          for (final session in matching) {
            await vectors.deleteSession(session.id);
          }
          await vectors.deleteBySourcePrefix(
            MemoryVectorIndexer.characterSummaryPrefix(characterId),
          );
        } catch (_) {
          // 向量索引库不可用或无原生 SQLite 运行时，不阻塞删卡清理。
        } finally {
          await vectors.close();
        }
      }
      if (loaded.hasUnreadableRecords) {
        throw const ChatSessionFailure(ChatSessionFailureKind.load);
      }
    } catch (error, stackTrace) {
      developer.log(
        '角色关联会话及插件状态清理失败',
        name: 'Nyx.library',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _deleteImported(String id, {bool Function()? isCurrent}) =>
      _exclusive(id, (directory) async {
        await _checkDirectory(directory);
        final state = await _removalState(directory);
        if (state?.single == 49) return;
        if (isCurrent != null && !isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        final source = await _storage(directory).read();
        if (source == null) {
          throw const FileSystemException('Missing character document');
        }
        final next = CharacterVariableDocument.fenceForRemoval(source, id);
        final trash = trashRepository;
        if (trash != null) {
          try {
            final card = decodeCharacterDocument(source, id: id);
            await trash.moveToTrash(
              TrashItem.forDeletion(
                category: TrashItemCategory.character,
                originalId: id,
                title: card.name,
                payload: {
                  'format': 'nyx-character-trash',
                  'version': 1,
                  'characterId': id,
                  'document': _restoreComparisonDocument(
                    _restoreJson(source),
                    const <String, dynamic>{},
                  ),
                  if (await _readExportPortrait(directory) case final portrait?)
                    'portrait': base64Encode(portrait),
                  if (await _readExportOfflineAssets(directory, source)
                      case final assets when assets.isNotEmpty)
                    'offlineAssets': {
                      for (final entry in assets.entries)
                        entry.key: base64Encode(entry.value),
                    },
                  if (await _readExportNativeScriptFiles(directory, source)
                      case final scripts when scripts.isNotEmpty)
                    'nativeScriptFiles': {
                      for (final entry in scripts.entries)
                        entry.key: base64Encode(entry.value),
                    },
                },
              ),
            );
          } catch (error, stackTrace) {
            // 回收站快照超出容量或写入失败时不阻断角色移除。
            developer.log(
              '角色移入回收站失败，降级为直接移除',
              name: 'Nyx.library',
              level: 900,
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
        if (isCurrent != null && !isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        await _storage(directory)
            .replace(expected: source, next: next, isCurrent: isCurrent);
        await _removalFile(directory).replace(
          expected: state,
          next: Uint8List.fromList([49]),
          isCurrent: isCurrent,
        );
      }, isCurrent: isCurrent);

  Future<void> _deleteImportedGuarded(
    String id, {
    required bool Function() isCurrent,
  }) => _deleteImported(id, isCurrent: isCurrent);

  Future<bool> _withAvailableImported(
    String id,
    void Function(CharacterCard) action,
  ) => _exclusive(id, (directory) async {
    if (await _type(directory) == FileSystemEntityType.notFound) return false;
    if ((await _removalState(directory))?.single == 49) return false;
    action(await _readCard(directory, id));
    return true;
  });
}
