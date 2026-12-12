part of 'local_character_repository.dart';

extension _LocalCharacterExport on LocalCharacterRepository {
  Future<CharacterExportResult> _exportCardAs(
    CharacterCard card,
    CharacterExportFormat format,
  ) async {
    if (card.source == TestCharacterSource.test) {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedSource,
      );
    }
    final imported = card.source == TestCharacterSource.imported;
    if (format == CharacterExportFormat.png && !imported) {
      throw const CharacterExportException(
        CharacterExportIssue.missingPortrait,
      );
    }
    final native = card.format == CharacterCardFormat.nyxCard;
    final nativePackage = native && format == CharacterExportFormat.json;
    final (source, portrait, offlineAssets, nativeScriptFiles) = imported
        ? await _readExportSource(
            card.id,
            format: format,
            nativePackage: nativePackage,
          )
        : (
            null,
            null,
            const <String, Uint8List>{},
            const <String, Uint8List>{},
          );
    final document = format == CharacterExportFormat.json
        ? native
              ? await encodeNyxCardPackageExport(
                  card,
                  sourceDocument: source,
                  portraitBytes: portrait,
                  offlineAssets: offlineAssets,
                  nativeScriptFiles: nativeScriptFiles,
                )
              : encodeCharacterCardExport(card, sourceDocument: source)
        : await encodeCharacterCardPackageExport(
            card,
            sourceDocument: source,
            portraitBytes: portrait,
            format: format,
            offlineAssets: offlineAssets,
          );
    try {
      final result = await _saveDocument(
        suggestedName: document.suggestedName,
        mimeType: nativePackage
            ? 'application/zip'
            : switch (format) {
                CharacterExportFormat.json => 'application/json',
                CharacterExportFormat.png => 'image/png',
                CharacterExportFormat.charx => 'application/octet-stream',
              },
        bytes: document.bytes,
      );
      return switch (result) {
        LocalDocumentSaveResult.saved => CharacterExportResult.saved,
        LocalDocumentSaveResult.cancelled => CharacterExportResult.cancelled,
      };
    } on LocalDocumentSaveException catch (error) {
      throw CharacterExportException(switch (error.issue) {
        LocalDocumentSaveIssue.unavailable => CharacterExportIssue.unavailable,
        LocalDocumentSaveIssue.busy => CharacterExportIssue.busy,
        LocalDocumentSaveIssue.failed => CharacterExportIssue.saveFailed,
      });
    } on Exception {
      throw const CharacterExportException(CharacterExportIssue.saveFailed);
    }
  }

  Future<
    (Uint8List, Uint8List?, Map<String, Uint8List>, Map<String, Uint8List>)
  >
  _readExportSource(
    String id, {
    required CharacterExportFormat format,
    bool nativePackage = false,
  }) async {
    if (!_validId(id)) {
      throw const CharacterExportException(CharacterExportIssue.invalidCard);
    }
    try {
      return await _exclusive(id, (directory) async {
        if (await _type(directory) == FileSystemEntityType.notFound ||
            (await _removalState(directory))?.single == 49) {
          throw const CharacterExportException(
            CharacterExportIssue.missingSource,
          );
        }
        final bytes = await _storage(directory).read();
        if (bytes == null) {
          throw const CharacterExportException(
            CharacterExportIssue.missingSource,
          );
        }
        final portrait = format == CharacterExportFormat.json && !nativePackage
            ? null
            : await _readExportPortrait(directory);
        final offlineAssets =
            format == CharacterExportFormat.charx || nativePackage
            ? await _readExportOfflineAssets(directory, bytes)
            : const <String, Uint8List>{};
        final nativeScriptFiles = nativePackage
            ? await _readExportNativeScriptFiles(directory, bytes)
            : const <String, Uint8List>{};
        return (bytes, portrait, offlineAssets, nativeScriptFiles);
      });
    } on CharacterExportException {
      rethrow;
    } on DocumentTooLargeException {
      throw const CharacterExportException(CharacterExportIssue.tooLarge);
    } on Exception {
      throw const CharacterExportException(
        CharacterExportIssue.unreadableSource,
      );
    }
  }

  Future<Uint8List?> _readExportPortrait(Directory directory) async {
    // Never open CharacterCard.portraitPath or a path from a card/package.
    // AtomicDocumentFile refuses non-regular files and bounds the read.
    try {
      return await _storage(
        directory,
        fileName: LocalCharacterRepository._portraitFileName,
        maxBytes: null,
      ).read();
    } on DocumentTooLargeException {
      rethrow;
    } on Exception {
      throw const CharacterExportException(
        CharacterExportIssue.unreadablePortrait,
      );
    }
  }

  Future<Map<String, Uint8List>> _readExportOfflineAssets(
    Directory directory,
    Uint8List source,
  ) async {
    try {
      final stored = await _offlineAssetStorage(directory).read();
      final assets = stored == null
          ? const <String, Uint8List>{}
          : CharacterOfflineAssetDocument.decode(stored, source);
      final sprites = await _readExpressionSprites(directory, source);
      return {...assets, ...sprites};
    } on FileSystemException {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedResources,
      );
    } on FormatException {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedResources,
      );
    }
  }

  Future<Map<String, Uint8List>> _readExportNativeScriptFiles(
    Directory directory,
    Uint8List source,
  ) async {
    try {
      final stored = await _nativeScriptStorage(directory).read();
      if (stored == null) {
        final script = CharacterNativeScriptDocument.blueprintOf(source);
        if (script != null) {
          throw const CharacterExportException(
            CharacterExportIssue.unsupportedResources,
          );
        }
        return const {};
      }
      return CharacterNativeScriptDocument.decode(stored, source);
    } on CharacterExportException {
      rethrow;
    } on FileSystemException {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedResources,
      );
    } on FormatException {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedResources,
      );
    }
  }
}
