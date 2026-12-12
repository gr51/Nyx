part of 'local_character_repository.dart';

extension _LocalCharacterDocuments on LocalCharacterRepository {
  Future<Map<String, Uint8List>> _loadOfflineAssets(String characterId) async {
    if (!_validId(characterId)) return const {};
    try {
      return await _exclusive<Map<String, Uint8List>>(characterId, (
        directory,
      ) async {
        if (await _type(directory) == FileSystemEntityType.notFound ||
            (await _removalState(directory))?.single == 49) {
          return const {};
        }
        final stored = await _readOptionalAssetDocument(
          _offlineAssetStorage(directory),
        );
        final assets = <String, Uint8List>{};
        if (stored != null && stored.isNotEmpty) {
          try {
            final decoded = stored.length >= 32 * 1024
                ? await _decodeOfflineAssetBundleAsync(stored)
                : _decodeOfflineAssetBundleFast(stored);
            assets.addAll(decoded);
          } on FormatException {
            // 侧车损坏时仍可显示合规的托管头像。
          }
        }
        // 声明素材优先；额外的头像别名只读固定私有文件。
        if (!assets.containsKey(LocalCharacterRepository._portraitFileName)) {
          final portrait = await _readOptionalAssetDocument(
            _storage(
              directory,
              fileName: LocalCharacterRepository._portraitFileName,
              maxBytes: CharacterOfflineAssetSelection.maxEntryBytes,
            ),
          );
          if (portrait != null && portrait.isNotEmpty) {
            assets[LocalCharacterRepository._portraitFileName] = portrait;
          }
        }
        return Map.unmodifiable(assets);
      });
    } on FileSystemException {
      return const {};
    } on DocumentTooLargeException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  Future<Map<String, Object?>?> _loadPublicData(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          LocalCharacterRepository._publicDataCache.remove(directory.path);
          return null;
        }
        final file = _document(directory);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) {
          LocalCharacterRepository._publicDataCache.remove(directory.path);
          return null;
        }
        final cacheKey = directory.path;
        final cached = LocalCharacterRepository._publicDataCache[cacheKey];
        if (cached != null &&
            cached.size == stat.size &&
            cached.modifiedMicros == stat.modified.microsecondsSinceEpoch) {
          return cached.data;
        }
        final source = await _storage(directory).read();
        if (source == null) return null;
        final data = source.length >= 64 * 1024
            ? await _extractPublicDataAsync(source)
            : _extractPublicData(source);
        if (data == null) return null;
        if (LocalCharacterRepository._publicDataCache.length >= 32) {
          LocalCharacterRepository._publicDataCache.remove(LocalCharacterRepository._publicDataCache.keys.first);
        }
        LocalCharacterRepository._publicDataCache[cacheKey] = _PublicDataCacheEntry(
          size: stat.size,
          modifiedMicros: stat.modified.microsecondsSinceEpoch,
          data: data,
        );
        return data;
      });
    } on DocumentTooLargeException {
      return null;
    } on CharacterExportException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<Uint8List?> _readCardSourceDocument(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          return null;
        }
        return _storage(directory).read();
      });
    } on DocumentTooLargeException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<Uint8List?> _readCardDocument(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          LocalCharacterRepository._publicDocumentCache.remove(directory.path);
          return null;
        }
        final stat = await _document(directory).stat();
        if (stat.type != FileSystemEntityType.file) {
          LocalCharacterRepository._publicDocumentCache.remove(directory.path);
          return null;
        }
        final cacheKey = directory.path;
        final cached = LocalCharacterRepository._publicDocumentCache[cacheKey];
        if (cached != null &&
            cached.size == stat.size &&
            cached.modifiedMicros == stat.modified.microsecondsSinceEpoch) {
          return cached.bytes;
        }
        final source = await _storage(directory).read();
        if (source == null) return null;
        final bytes = source.length >= 64 * 1024
            ? await _projectPublicDocumentAsync(source, characterId)
            : projectCharacterPublicDocument(source, characterId: characterId);
        if (LocalCharacterRepository._publicDocumentCache.length >= 8) {
          LocalCharacterRepository._publicDocumentCache.remove(LocalCharacterRepository._publicDocumentCache.keys.first);
        }
        LocalCharacterRepository._publicDocumentCache[cacheKey] = _PublicDocumentCacheEntry(
          size: stat.size,
          modifiedMicros: stat.modified.microsecondsSinceEpoch,
          bytes: bytes,
        );
        return bytes;
      });
    } on CharacterSaveException {
      return null;
    } on CharacterImportException {
      return null;
    } on CharacterExportException {
      return null;
    } on DocumentTooLargeException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<Map<String, Object?>?> _readCardDocumentProjection(
    String characterId,
    List<String> fields,
  ) async {
    if (!_validId(characterId) || fields.isEmpty) return null;
    final normalizedFields = List<String>.unmodifiable(fields);
    final fieldsKey = _projectionFieldsHash(normalizedFields);
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          return null;
        }
        final stat = await _document(directory).stat();
        if (stat.type != FileSystemEntityType.file) {
          return null;
        }
        final size = stat.size;
        final modifiedMicros = stat.modified.microsecondsSinceEpoch;
        final memKey = '${directory.path}#$fieldsKey';
        final memHit = LocalCharacterRepository._projectedDocumentCache[memKey];
        if (memHit != null &&
            memHit.size == size &&
            memHit.modifiedMicros == modifiedMicros) {
          return memHit.content;
        }
        final sidecar = File.fromUri(
          directory.uri.resolve('.card-proj-$fieldsKey.json'),
        );
        try {
          if (await sidecar.exists()) {
            final raw = await sidecar.readAsString();
            final parsed = raw.length >= 64 * 1024
                ? await Isolate.run(() => jsonDecode(raw))
                : jsonDecode(raw);
            if (parsed is Map &&
                parsed['size'] == size &&
                parsed['modifiedMicros'] == modifiedMicros &&
                parsed['content'] is Map) {
              final content = (parsed['content'] as Map)
                  .cast<String, Object?>();
              _rememberProjectedDocument(
                memKey,
                size: size,
                modifiedMicros: modifiedMicros,
                content: content,
              );
              return content;
            }
          }
        } catch (_) {
          // 旁路缓存损坏或不可读时静默回退到主文档重建。
        }
        final cachedPublic = LocalCharacterRepository._publicDocumentCache[directory.path];
        final Map<String, Object?>? projected;
        if (cachedPublic != null &&
            cachedPublic.size == size &&
            cachedPublic.modifiedMicros == modifiedMicros) {
          projected = cachedPublic.bytes.length >= 64 * 1024
              ? await _projectFieldsFromPublicBytesAsync(
                  cachedPublic.bytes,
                  normalizedFields,
                )
              : _projectFieldsFromPublicBytes(
                  cachedPublic.bytes,
                  normalizedFields,
                );
        } else {
          final source = await _storage(directory).read();
          if (source == null) return null;
          projected = source.length >= 64 * 1024
              ? await _projectPublicAndFieldsAsync(
                  source,
                  characterId,
                  normalizedFields,
                )
              : _projectPublicAndFields(
                  source,
                  characterId,
                  normalizedFields,
                );
        }
        if (projected == null) return null;
        _rememberProjectedDocument(
          memKey,
          size: size,
          modifiedMicros: modifiedMicros,
          content: projected,
        );
        try {
          final encodedSidecar = jsonEncode({
            'size': size,
            'modifiedMicros': modifiedMicros,
            'content': projected,
          });
          final tmp = File.fromUri(
            directory.uri.resolve('.card-proj-$fieldsKey.tmp'),
          );
          await tmp.writeAsString(encodedSidecar, flush: false);
          await tmp.rename(sidecar.path);
        } catch (_) {
          // 旁路缓存写入失败不影响主流程返回。
        }
        return projected;
      });
    } on CharacterSaveException {
      return null;
    } on CharacterImportException {
      return null;
    } on CharacterExportException {
      return null;
    } on DocumentTooLargeException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static void _rememberProjectedDocument(
    String key, {
    required int size,
    required int modifiedMicros,
    required Map<String, Object?> content,
  }) {
    if (LocalCharacterRepository._projectedDocumentCache.length >= 16) {
      LocalCharacterRepository._projectedDocumentCache.remove(LocalCharacterRepository._projectedDocumentCache.keys.first);
    }
    LocalCharacterRepository._projectedDocumentCache[key] = _ProjectedDocumentCacheEntry(
      size: size,
      modifiedMicros: modifiedMicros,
      content: content,
    );
  }

  Future<({int length, int modifiedMicros})?> _readCardDocumentStat(
    String characterId,
  ) async {
    if (!_validId(characterId)) return null;
    try {
      final root = await _root();
      final directory = Directory.fromUri(root.uri.resolve('$characterId/'));
      if (await _type(directory) != FileSystemEntityType.directory ||
          (await _removalState(directory))?.single == 49) {
        return null;
      }
      final stat = await _document(directory).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return (
        length: stat.size,
        modifiedMicros: stat.modified.microsecondsSinceEpoch,
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<Uint8List?> _readCardPortrait(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          return null;
        }
        final source = await _storage(directory).read();
        if (source == null) return null;
        decodeCharacterDocument(source, id: characterId);
        final bytes = await _readExportPortrait(directory);
        return bytes != null &&
                isStaticCharacterOfflineImage(LocalCharacterRepository._portraitFileName, bytes)
            ? bytes
            : null;
      });
    } on CharacterImportException {
      return null;
    } on CharacterExportException {
      return null;
    } on DocumentTooLargeException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<SavedCharacter> _replaceCardDocument(
    String characterId,
    Uint8List document, {
    required Uint8List expected,
    Uint8List? portrait,
    required bool Function() isCurrent,
  }) async {
    if (!_validId(characterId)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    // 跨异步等待前冻结所有调用方字节，避免排队期间改变 CAS 或待发布内容。
    final snapshot = Uint8List.fromList(document);
    final before = Uint8List.fromList(expected);
    final image = portrait == null ? null : Uint8List.fromList(portrait);
    if (image != null &&
        !isStaticCharacterOfflineImage(LocalCharacterRepository._portraitFileName, image)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    try {
      return await _exclusive(characterId, (directory) async {
        if (!isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        final source = await _storage(directory).read();
        if (source == null) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        // 完整公开投影在同一角色锁内比较；大文档移至后台 Isolate 避免阻塞 UI 主线程。
        final offlineAssets = await _offlineAssetStorage(directory).read();
        final Uint8List next;
        if (source.length >= 64 * 1024 || snapshot.length >= 64 * 1024) {
          next = await _prepareReplacedCardDocumentAsync(
            source: source,
            before: before,
            snapshot: snapshot,
            characterId: characterId,
            offlineAssets: offlineAssets,
          );
        } else {
          next = _prepareReplacedCardDocument(
            source: source,
            before: before,
            snapshot: snapshot,
            characterId: characterId,
            offlineAssets: offlineAssets,
          );
        }
        final decoded = await _decodeCharacterDocumentAsync(next, characterId);
        final card = image == null
            ? await _withPortrait(decoded, directory)
            : decoded.withPortraitPath(_portrait(directory).path);
        if (image == null) {
          await _storage(directory)
              .replace(expected: source, next: next, isCurrent: isCurrent);
          LocalCharacterRepository._publicDataCache.remove(directory.path);
          LocalCharacterRepository._publicDocumentCache.remove(directory.path);
          LocalCharacterRepository._projectedDocumentCache.removeWhere(
            (key, _) => key.startsWith('${directory.path}#'),
          );
        } else {
          // 沿用编辑器的头像发布顺序：先暂存，正文 CAS 成功后替换托管头像。
          // 取消或冲突均发生在正文发布前，不会改动原头像。
          await _checkDirectory(directory);
          final staging = await directory.createTemp('.card-portrait-');
          try {
            await _checkDirectory(staging);
            final pending = _portrait(staging);
            await pending.writeAsBytes(image, flush: true);
            if (await FileSystemEntity.type(pending.path, followLinks: false) !=
                FileSystemEntityType.file) {
              throw const FileSystemException('Invalid staged portrait');
            }
            await _storage(directory)
                .replace(expected: source, next: next, isCurrent: isCurrent);
            LocalCharacterRepository._publicDataCache.remove(directory.path);
            LocalCharacterRepository._publicDocumentCache.remove(directory.path);
            LocalCharacterRepository._projectedDocumentCache.removeWhere(
              (key, _) => key.startsWith('${directory.path}#'),
            );
            await pending.rename(_portrait(directory).path);
          } finally {
            if (await _type(staging) == FileSystemEntityType.directory) {
              await staging.delete(recursive: true);
            }
          }
        }
        return (card: card, added: false);
      });
    } on DocumentConflictException {
      throw const CharacterSaveException(CharacterSaveIssue.conflict);
    } on DocumentWriteCancelledException {
      throw const CharacterSaveException(CharacterSaveIssue.conflict);
    } on CharacterImportException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on CharacterExportException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on ChatSessionFailure {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on DocumentTooLargeException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on FormatException {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    } on FileSystemException {
      throw const CharacterSaveException(CharacterSaveIssue.unavailable);
    }
  }

  Future<NyxCardNativeBlueprint?> _loadNativeBlueprint(
    String characterId,
  ) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        final cacheKey = directory.path;
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          LocalCharacterRepository._blueprintCache.remove(cacheKey);
          return null;
        }
        final storage = _storage(directory);
        final file = _document(directory);
        FileStat? stat;
        try {
          stat = await file.stat();
        } on Object {
          stat = null;
        }
        if (stat != null && stat.type == FileSystemEntityType.file) {
          final cached = LocalCharacterRepository._blueprintCache[cacheKey];
          final modifiedMicros = stat.modified.microsecondsSinceEpoch;
          if (cached != null &&
              cached.modifiedMicros == modifiedMicros &&
              cached.size == stat.size) {
            return cached.value;
          }
          final source = await storage.read();
          if (source == null) {
            LocalCharacterRepository._blueprintCache.remove(cacheKey);
            return null;
          }
          final envelope = decodeNyxCardDocument(source);
          final value = envelope is NyxCardDocumentSuccess
              ? decodeNyxCardNativeBlueprint(envelope)
              : null;
          if (LocalCharacterRepository._blueprintCache.length >= 64) {
            LocalCharacterRepository._blueprintCache.remove(LocalCharacterRepository._blueprintCache.keys.first);
          }
          LocalCharacterRepository._blueprintCache[cacheKey] = (
            modifiedMicros: modifiedMicros,
            size: stat.size,
            value: value,
          );
          return value;
        }
        LocalCharacterRepository._blueprintCache.remove(cacheKey);
        final source = await storage.read();
        if (source == null) return null;
        final envelope = decodeNyxCardDocument(source);
        if (envelope is! NyxCardDocumentSuccess) return null;
        return decodeNyxCardNativeBlueprint(envelope);
      });
    } on DocumentTooLargeException {
      return null;
    } on CharacterExportException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
