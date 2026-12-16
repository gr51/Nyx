part of 'local_character_repository.dart';

extension _LocalCharacterImportSummary on LocalCharacterRepository {
  Future<List<CharacterCard>> _loadImported() async {
    final root = await _root();
    if (!await root.exists()) return const [];
    final ids = <String>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (_validId(id)) ids.add(id);
    }
    final loaded = await Future.wait(
      ids.map((id) async {
        CharacterCard? found;
        try {
          await withAvailableImported(id, (card) => found = card);
          return found;
        } on CharacterImportException {
          return null;
        } on DocumentTooLargeException {
          return null;
        } on FileSystemException {
          return null;
        } on FormatException {
          return null;
        }
      }),
    );
    final cards = <CharacterCard>[for (final card in loaded) ?card];
    cards.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    return List.unmodifiable(cards);
  }

  Future<List<CharacterCardSummary>> _listCardSummaries() async {
    final root = await _root();
    if (!await root.exists()) return const [];
    final ids = <String>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (_validId(id)) ids.add(id);
    }
    final summaries = <CharacterCardSummary>[];
    const batchSize = 8;
    for (var start = 0; start < ids.length; start += batchSize) {
      final slice = ids.skip(start).take(batchSize);
      final batch = await Future.wait(
        slice.map((id) => _readCardSummary(root, id)),
      );
      for (final item in batch) {
        if (item != null) summaries.add(item);
      }
    }
    summaries.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    return List.unmodifiable(summaries);
  }

  Future<CharacterCardSummary?> _readCardSummary(
    Directory root,
    String id,
  ) async {
    try {
      final directory = Directory.fromUri(root.uri.resolve('$id/'));
      if (await _type(directory) != FileSystemEntityType.directory ||
          (await _removalState(directory))?.single == 49) {
        return null;
      }
      final stat = await _document(directory).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      final size = stat.size;
      final modifiedMicros = stat.modified.microsecondsSinceEpoch;
      final portraitType = await FileSystemEntity.type(
        _portrait(directory).path,
        followLinks: false,
      );
      if (portraitType != FileSystemEntityType.notFound &&
          portraitType != FileSystemEntityType.file) {
        return null;
      }
      final hasPortrait = portraitType == FileSystemEntityType.file;
      final memKey = directory.path;
      final memHit = LocalCharacterRepository._summaryCache[memKey];
      if (memHit != null &&
          memHit.size == size &&
          memHit.modifiedMicros == modifiedMicros) {
        return (
          id: id,
          name: memHit.name,
          hasPortrait: hasPortrait,
          documentLength: size,
          documentModifiedMicros: modifiedMicros,
        );
      }
      final cachedCard = LocalCharacterRepository._readCardCache[memKey];
      if (cachedCard != null &&
          cachedCard.length == size &&
          cachedCard.modifiedMicros == modifiedMicros) {
        _rememberSummary(
          memKey,
          size: size,
          modifiedMicros: modifiedMicros,
          name: cachedCard.card.name,
        );
        return (
          id: id,
          name: cachedCard.card.name,
          hasPortrait: hasPortrait,
          documentLength: size,
          documentModifiedMicros: modifiedMicros,
        );
      }
      final sidecar = File.fromUri(directory.uri.resolve('.card-summary.json'));
      try {
        if (await sidecar.exists()) {
          final parsed = jsonDecode(await sidecar.readAsString());
          if (parsed is Map &&
              parsed['size'] == size &&
              parsed['modifiedMicros'] == modifiedMicros &&
              parsed['name'] is String) {
            final name = parsed['name'] as String;
            _rememberSummary(
              memKey,
              size: size,
              modifiedMicros: modifiedMicros,
              name: name,
            );
            return (
              id: id,
              name: name,
              hasPortrait: hasPortrait,
              documentLength: size,
              documentModifiedMicros: modifiedMicros,
            );
          }
        }
      } catch (_) {
        // 摘要旁路缓存损坏时回退到主文档解码重建。
      }
      return await _exclusive(id, (lockedDir) async {
        if (await _type(lockedDir) != FileSystemEntityType.directory ||
            (await _removalState(lockedDir))?.single == 49) {
          return null;
        }
        final lockedStat = await _document(lockedDir).stat();
        if (lockedStat.type != FileSystemEntityType.file) return null;
        final card = await _readCard(lockedDir, id);
        final lockedSize = lockedStat.size;
        final lockedModified = lockedStat.modified.microsecondsSinceEpoch;
        _rememberSummary(
          lockedDir.path,
          size: lockedSize,
          modifiedMicros: lockedModified,
          name: card.name,
        );
        try {
          final encoded = jsonEncode({
            'size': lockedSize,
            'modifiedMicros': lockedModified,
            'name': card.name,
          });
          final lockedSidecar = File.fromUri(
            lockedDir.uri.resolve('.card-summary.json'),
          );
          final tmp = File.fromUri(lockedDir.uri.resolve('.card-summary.tmp'));
          await tmp.writeAsString(encoded, flush: false);
          await tmp.rename(lockedSidecar.path);
        } catch (_) {
          // 旁路缓存写入失败不影响摘要返回。
        }
        return (
          id: id,
          name: card.name,
          hasPortrait: card.portraitPath != null,
          documentLength: lockedSize,
          documentModifiedMicros: lockedModified,
        );
      });
    } on CharacterImportException {
      return null;
    } on DocumentTooLargeException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static void _rememberSummary(
    String key, {
    required int size,
    required int modifiedMicros,
    required String name,
  }) {
    if (LocalCharacterRepository._summaryCache.length >= 256) {
      LocalCharacterRepository._summaryCache.remove(LocalCharacterRepository._summaryCache.keys.first);
    }
    LocalCharacterRepository._summaryCache[key] = _SummaryCacheEntry(
      size: size,
      modifiedMicros: modifiedMicros,
      name: name,
    );
  }

  Future<SavedCharacter> _saveImportPublic(CharacterImportDraft draft) async {
    final id = draft.card.id;
    if (LocalCharacterRepository._importId.stringMatch(id) != id) throw ArgumentError.value(id, 'id');
    return _exclusive(id, (destination) => _saveImport(draft, destination));
  }

  Future<SavedCharacter> _saveImportGuarded(
    CharacterImportDraft draft, {
    required bool Function() isCurrent,
  }) async {
    final id = draft.card.id;
    if (LocalCharacterRepository._importId.stringMatch(id) != id) throw ArgumentError.value(id, 'id');
    return _exclusive(
      id,
      (destination) => _saveImport(draft, destination, isCurrent: isCurrent),
      isCurrent: isCurrent,
    );
  }

  Future<SavedCharacter> _saveImport(
    CharacterImportDraft draft,
    Directory destination, {
    bool Function()? isCurrent,
  }) async {
    final id = draft.card.id;
    final root = await _root();
    if (isCurrent != null && !isCurrent()) {
      throw const CharacterSaveException(CharacterSaveIssue.unavailable);
    }
    if (await destination.exists()) {
      final state = await _removalState(destination);
      final source = await _readRequiredSource(destination);
      final card = await _withPortrait(
        await _decodeCharacterDocumentAsync(source, id),
        destination,
      );
      // 重导同一旧 CHARX 时补齐新支持的素材，不覆盖已编辑卡片或已有素材。
      await _persistOfflineAssets(
        destination,
        source,
        draft.offlineAssets,
        backfill: true,
        isCurrent: isCurrent,
      );
      await _persistNativeScriptFiles(
        destination,
        source,
        {
          for (final entry in draft.nativeScriptFiles.entries)
            entry.key: Uint8List.fromList(entry.value),
        },
        backfill: true,
        isCurrent: isCurrent,
      );
      if (isCurrent != null && !isCurrent()) {
        throw const CharacterSaveException(CharacterSaveIssue.unavailable);
      }
      final removed = state?.single == 49;
      if (removed) {
        if (isCurrent != null && !isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        await _removalFile(destination).replace(
          expected: state,
          next: Uint8List.fromList([48]),
          isCurrent: isCurrent,
        );
      }
      return (card: card, added: removed);
    }

    // 先写完整记录，再统一发布角色目录。
    final staging = await root.createTemp('.import-');
    try {
      final source = await _prepareImportDocumentAsync(
        draft.sourceDocument,
        id,
      );
      if (isCurrent != null && !isCurrent()) {
        throw const CharacterSaveException(CharacterSaveIssue.unavailable);
      }
      await _document(staging).writeAsBytes(source, flush: true);
      final portrait = draft.portraitBytes;
      if (portrait != null) {
        await _portrait(staging).writeAsBytes(portrait, flush: true);
      }
      await _persistOfflineAssets(staging, source, draft.offlineAssets);
      await _persistNativeScriptFiles(staging, source, {
        for (final entry in draft.nativeScriptFiles.entries)
          entry.key: Uint8List.fromList(entry.value),
      });
      if (isCurrent != null && !isCurrent()) {
        throw const CharacterSaveException(CharacterSaveIssue.unavailable);
      }
      try {
        await staging.rename(destination.path);
      } on FileSystemException {
        if (!await destination.exists()) rethrow;
        return (card: await _readCard(destination, id), added: false);
      }
      return (
        card: portrait == null
            ? draft.card
            : draft.card.withPortraitPath(_portrait(destination).path),
        added: true,
      );
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<void> _persistNativeScriptFiles(
    Directory directory,
    Uint8List source,
    Map<String, Uint8List> files, {
    bool backfill = false,
    bool Function()? isCurrent,
  }) async {
    final storage = _nativeScriptStorage(directory);
    final expected = backfill ? await storage.read() : null;
    if (files.isEmpty) {
      if (backfill) return;
      final bytes = await _encodeEmptyNativeScriptFilesAsync(source);
      if (bytes == null) return;
      await storage.replace(
        expected: expected,
        next: bytes,
        isCurrent: isCurrent,
      );
      return;
    }
    final Uint8List? bytes;
    try {
      bytes = backfill
          ? await _backfillNativeScriptFilesAsync(source, expected, files)
          : await _encodeNativeScriptFilesAsync(source, files);
    } on FormatException {
      if (backfill) return;
      rethrow;
    }
    if (bytes == null) return;
    await storage.replace(
      expected: expected,
      next: bytes,
      isCurrent: isCurrent,
    );
  }

  Future<void> _persistOfflineAssets(
    Directory directory,
    Uint8List source,
    Map<String, Uint8List> assets, {
    bool backfill = false,
    bool Function()? isCurrent,
  }) async {
    if (assets.isEmpty) return;
    final storage = _offlineAssetStorage(directory);
    final expected = backfill ? await storage.read() : null;
    final Uint8List? bytes;
    try {
      bytes = backfill
          ? await _backfillOfflineAssetsAsync(source, expected, assets)
          : await _encodeOfflineAssetsAsync(source, assets);
    } on FormatException {
      // 原记录可能不再含导入时的声明；重导不改写现存卡来强行匹配。
      if (backfill) return;
      rethrow;
    }
    if (bytes == null) return;
    await storage.replace(
      expected: expected,
      next: bytes,
      isCurrent: isCurrent,
    );
  }

  Future<Uint8List> _readRequiredSource(Directory directory) async {
    final bytes = await _storage(directory).read();
    if (bytes == null) {
      throw const CharacterImportException(CharacterImportIssue.invalidCard);
    }
    return bytes;
  }

  Future<CharacterCard> _readCard(Directory directory, String id) async {
    final document = _document(directory);
    final stat = await document.stat();
    final portrait = _portrait(directory);
    final portraitType = await FileSystemEntity.type(
      portrait.path,
      followLinks: false,
    );
    final portraitStat = portraitType == FileSystemEntityType.file
        ? await portrait.stat()
        : null;
    final key = directory.path;
    final cached = LocalCharacterRepository._readCardCache[key];
    if (cached != null &&
        stat.type == FileSystemEntityType.file &&
        cached.length == stat.size &&
        cached.modifiedMicros == stat.modified.microsecondsSinceEpoch &&
        cached.portraitType == portraitType &&
        cached.portraitLength == portraitStat?.size &&
        cached.portraitModifiedMicros ==
            portraitStat?.modified.microsecondsSinceEpoch) {
      return cached.card;
    }
    final bytes = await _readRequiredSource(directory);
    final card = await _withPortrait(
      await _decodeCharacterDocumentAsync(bytes, id),
      directory,
    );
    if (stat.type == FileSystemEntityType.file) {
      if (LocalCharacterRepository._readCardCache.length >= 64) {
        LocalCharacterRepository._readCardCache.remove(LocalCharacterRepository._readCardCache.keys.first);
      }
      LocalCharacterRepository._readCardCache[key] = _CardCacheEntry(
        length: stat.size,
        modifiedMicros: stat.modified.microsecondsSinceEpoch,
        portraitType: portraitType,
        portraitLength: portraitStat?.size,
        portraitModifiedMicros: portraitStat?.modified.microsecondsSinceEpoch,
        card: card,
      );
    }
    return card;
  }

  Future<CharacterCard> _withPortrait(
    CharacterCard card,
    Directory directory,
  ) async {
    final portrait = _portrait(directory);
    final type = await FileSystemEntity.type(portrait.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return card;
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Invalid character portrait');
    }
    return card.withPortraitPath(portrait.path);
  }

  File _document(Directory directory) =>
      File.fromUri(directory.uri.resolve('card.json'));

  File _portrait(Directory directory) =>
      File.fromUri(directory.uri.resolve(LocalCharacterRepository._portraitFileName));
}
