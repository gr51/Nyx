// 以同一角色锁保存卡片、托管素材和变量，协调编辑、导入、删除与读出。
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

import '../../../memory/data/repositories/local_memory_repository.dart';
import '../../../memory/data/repositories/sqlite_memory_vector_repository.dart';
import '../../../memory/domain/services/memory_vector_indexer.dart';
import '../../../plugins/data/repositories/local_plugin_session_state_repository.dart';
import '../../../stories/data/repositories/local_chat_session_repository.dart';
import '../../../stories/domain/models/chat_session.dart';
import '../../../stories/domain/models/chat_session_failure.dart';
import '../../../stories/domain/services/variable_document_owner.dart';
import '../../../stories/domain/models/variable_snapshot.dart';
import '../services/character_variable_document.dart';
import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_expression.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_organization.dart';
import '../../domain/repositories/character_repository.dart';
import '../../domain/repositories/character_variable_repository.dart';
import '../services/character_document_fields.dart';
import '../services/character_card_decoder.dart';
import '../services/character_variable_document_owner.dart';
import '../services/character_card_document_editor.dart';
import '../services/character_card_encoder.dart';
import '../services/character_public_document.dart';
import '../services/character_card_package_encoder.dart';
import '../services/nyxcard_package_codec.dart';
import '../services/nyxcard_document_codec.dart';
import '../services/nyx_card_native_codec.dart';
import '../services/character_native_script_document.dart';
import '../../domain/models/nyx_card_native_blueprint.dart';
import '../services/character_expression_assets.dart';
import '../services/character_offline_assets.dart';
import '../services/character_offline_image.dart';
import '../services/character_organization_mapper.dart';
import '../services/character_organization_store.dart';

final class LocalCharacterRepository
    implements
        CharacterRepository,
        RestorableCharacterRepository,
        CharacterFormatExportRepository,
        CharacterOfflineAssetRepository,
        CharacterPublicDataRepository,
        CharacterDocumentRepository,
        CharacterSourceDocumentRepository,
        CharacterProjectedDocumentRepository,
        CharacterSummaryRepository,
        CharacterNativeBlueprintRepository,
        CharacterNativeScriptRepository,
        CharacterPortraitEditRepository,
        CharacterExpressionEditRepository,
        CharacterExpressionSpriteRepository,
        CharacterVariableRepository {
  const LocalCharacterRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this._saveDocument = saveLocalDocument,
    this.trashRepository,
  });

  static const directoryName = 'characters-v1';
  static const organizationFileName = 'nyx-character-organization.json';
  static const removalFileName = 'library-removal.json';
  static const _portraitFileName = characterOfflinePortraitName;
  static final _importId = RegExp(r'^import-[0-9a-f]{64}$');
  static final _createdId = RegExp(r'^[0-9a-f]{32}$');
  // 目录列举与插件文档读取会反复解码同一张卡；按文档和头像的文件状态复用已解析结果。
  static final _readCardCache = <String, _CardCacheEntry>{};
  static final _publicDataCache = <String, _PublicDataCacheEntry>{};
  static final _publicDocumentCache = <String, _PublicDocumentCacheEntry>{};
  static final _projectedDocumentCache =
      <String, _ProjectedDocumentCacheEntry>{};
  static final _summaryCache = <String, _SummaryCacheEntry>{};
  static final _variableSnapshotCache =
      <String, _VariableSnapshotCacheEntry>{};

  /// Backup publication replaces files outside this repository's write path.
  static void invalidateAfterRestore() {
    _readCardCache.clear();
    _blueprintCache.clear();
    _publicDataCache.clear();
    _publicDocumentCache.clear();
    _projectedDocumentCache.clear();
    _summaryCache.clear();
    _variableSnapshotCache.clear();
  }
  bool _validId(String id) =>
      _importId.stringMatch(id) == id || _createdId.stringMatch(id) == id;
  final Future<Directory> Function() _documentsDirectory;
  final SaveLocalDocument _saveDocument;
  final TrashRepository? trashRepository;
  @override
  Future<VariableDocumentOwner> openVariableOwner(String characterId) async {
    if (!_validId(characterId)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
    final owner = CharacterVariableDocumentOwner(
      characterId: characterId,
      transaction: <T>(CharacterVariableAction<T> action) =>
          _variableTransaction(characterId, action),
      cachedLoad: () => _readVariableSnapshotCached(characterId),
    );
    await owner.load();
    return owner;
  }

  Future<({String generation, VariableSnapshot snapshot})?>
  _readVariableSnapshotCached(String id) => _exclusive(id, (directory) async {
    if (await _type(directory) != FileSystemEntityType.directory ||
        (await _removalState(directory))?.single == 49) {
      _variableSnapshotCache.remove(directory.path);
      return null;
    }
    final stat = await _document(directory).stat();
    if (stat.type != FileSystemEntityType.file) {
      _variableSnapshotCache.remove(directory.path);
      return null;
    }
    final key = directory.path;
    final cached = _variableSnapshotCache[key];
    if (cached != null &&
        cached.size == stat.size &&
        cached.modifiedMicros == stat.modified.microsecondsSinceEpoch) {
      return (generation: cached.generation, snapshot: cached.snapshot);
    }
    final source = await _storage(directory).read();
    if (source == null) return null;
    final document = CharacterVariableDocument.decode(source, id);
    if (_variableSnapshotCache.length >= 32) {
      _variableSnapshotCache.remove(_variableSnapshotCache.keys.first);
    }
    _variableSnapshotCache[key] = _VariableSnapshotCacheEntry(
      size: stat.size,
      modifiedMicros: stat.modified.microsecondsSinceEpoch,
      generation: document.generation,
      snapshot: document.snapshot,
    );
    return (generation: document.generation, snapshot: document.snapshot);
  });

  Future<T> _variableTransaction<T>(
    String id,
    CharacterVariableAction<T> action,
  ) => _exclusive(id, (directory) async {
    Uint8List? source;
    if (await _type(directory) == FileSystemEntityType.directory &&
        (await _removalState(directory))?.single != 49) {
      source = await _storage(directory).read();
    }
    return action(
      source,
      (expected, next, canCommit) =>
          _commitVariableDocument(directory, expected, next, canCommit),
    );
  });

  /// All card writers share _exclusive. Keep byte CAS and lease admission next
  /// to publication; no sidecar, copying or delete-first replacement is used.
  Future<bool> _commitVariableDocument(
    Directory directory,
    Uint8List expected,
    Uint8List next,
    bool Function() canCommit,
  ) async {
    await _checkDirectory(directory);
    final staging = await directory.createTemp('.variables-');
    try {
      final pending = _document(staging);
      await pending.writeAsBytes(next, flush: true);
      final current = await _storage(directory).read();
      if (!_sameDocumentBytes(current, expected)) return false;
      if ((await _removalState(directory))?.single == 49) return false;
      await _checkDirectory(await _root());
      await _checkDirectory(directory);
      await _checkDirectory(staging);
      if (await FileSystemEntity.type(pending.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FileSystemException('Invalid staged character document');
      }
      // No awaited preparation between the lease check and rename submission.
      if (!canCommit()) return false;
      await pending.rename(_document(directory).path);
      _variableSnapshotCache.remove(directory.path);
      _publicDataCache.remove(directory.path);
      return true;
    } finally {
      if (await _type(staging) == FileSystemEntityType.directory) {
        await staging.delete(recursive: true);
      }
    }
  }

  static bool _sameDocumentBytes(Uint8List? a, Uint8List b) {
    if (a == null || a.length != b.length) return false;
    for (var index = 0; index < b.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  @override
  Future<CharacterExportResult> exportCard(CharacterCard card) =>
      exportCardAs(card, CharacterExportFormat.json);

  @override
  Future<CharacterExportResult> exportCardAs(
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
        fileName: _portraitFileName,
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

  @override
  Future<Map<String, Uint8List>> loadOfflineAssets(String characterId) async {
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
        if (!assets.containsKey(_portraitFileName)) {
          final portrait = await _readOptionalAssetDocument(
            _storage(
              directory,
              fileName: _portraitFileName,
              maxBytes: CharacterOfflineAssetSelection.maxEntryBytes,
            ),
          );
          if (portrait != null && portrait.isNotEmpty) {
            assets[_portraitFileName] = portrait;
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

  @override
  Future<Map<String, Object?>?> loadPublicData(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          _publicDataCache.remove(directory.path);
          return null;
        }
        final file = _document(directory);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) {
          _publicDataCache.remove(directory.path);
          return null;
        }
        final cacheKey = directory.path;
        final cached = _publicDataCache[cacheKey];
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
        if (_publicDataCache.length >= 32) {
          _publicDataCache.remove(_publicDataCache.keys.first);
        }
        _publicDataCache[cacheKey] = _PublicDataCacheEntry(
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

  @override
  Future<Uint8List?> readCardSourceDocument(String characterId) async {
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

  @override
  Future<Uint8List?> readCardDocument(String characterId) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          _publicDocumentCache.remove(directory.path);
          return null;
        }
        final stat = await _document(directory).stat();
        if (stat.type != FileSystemEntityType.file) {
          _publicDocumentCache.remove(directory.path);
          return null;
        }
        final cacheKey = directory.path;
        final cached = _publicDocumentCache[cacheKey];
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
        if (_publicDocumentCache.length >= 8) {
          _publicDocumentCache.remove(_publicDocumentCache.keys.first);
        }
        _publicDocumentCache[cacheKey] = _PublicDocumentCacheEntry(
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

  @override
  Future<Map<String, Object?>?> readCardDocumentProjection(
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
        final memHit = _projectedDocumentCache[memKey];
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
            final parsed = jsonDecode(raw);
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
        final cachedPublic = _publicDocumentCache[directory.path];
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
    if (_projectedDocumentCache.length >= 16) {
      _projectedDocumentCache.remove(_projectedDocumentCache.keys.first);
    }
    _projectedDocumentCache[key] = _ProjectedDocumentCacheEntry(
      size: size,
      modifiedMicros: modifiedMicros,
      content: content,
    );
  }

  @override
  Future<({int length, int modifiedMicros})?> readCardDocumentStat(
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

  @override
  Future<Uint8List?> readCardPortrait(String characterId) async {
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
                isStaticCharacterOfflineImage(_portraitFileName, bytes)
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

  @override
  Future<SavedCharacter> replaceCardDocument(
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
        !isStaticCharacterOfflineImage(_portraitFileName, image)) {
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
          _publicDataCache.remove(directory.path);
          _publicDocumentCache.remove(directory.path);
          _projectedDocumentCache.removeWhere(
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
            _publicDataCache.remove(directory.path);
            _publicDocumentCache.remove(directory.path);
            _projectedDocumentCache.removeWhere(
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

  static final _blueprintCache =
      <String, ({int modifiedMicros, int size, NyxCardNativeBlueprint? value})>{};

  @override
  Future<NyxCardNativeBlueprint?> loadNativeBlueprint(
    String characterId,
  ) async {
    if (!_validId(characterId)) return null;
    try {
      return await _exclusive(characterId, (directory) async {
        final cacheKey = directory.path;
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          _blueprintCache.remove(cacheKey);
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
          final cached = _blueprintCache[cacheKey];
          final modifiedMicros = stat.modified.microsecondsSinceEpoch;
          if (cached != null &&
              cached.modifiedMicros == modifiedMicros &&
              cached.size == stat.size) {
            return cached.value;
          }
          final source = await storage.read();
          if (source == null) {
            _blueprintCache.remove(cacheKey);
            return null;
          }
          final envelope = decodeNyxCardDocument(source);
          final value = envelope is NyxCardDocumentSuccess
              ? decodeNyxCardNativeBlueprint(envelope)
              : null;
          if (_blueprintCache.length >= 64) {
            _blueprintCache.remove(_blueprintCache.keys.first);
          }
          _blueprintCache[cacheKey] = (
            modifiedMicros: modifiedMicros,
            size: stat.size,
            value: value,
          );
          return value;
        }
        _blueprintCache.remove(cacheKey);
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

  @override
  Future<Map<String, Uint8List>> loadNativeScriptFiles(
    String characterId,
  ) async {
    if (!_validId(characterId)) return const {};
    try {
      return await _exclusive(characterId, (directory) async {
        if (await _type(directory) != FileSystemEntityType.directory ||
            (await _removalState(directory))?.single == 49) {
          return const {};
        }
        final source = await _storage(directory).read();
        if (source == null) return const {};
        final stored = await _nativeScriptStorage(directory).read();
        if (stored == null) return const {};
        return CharacterNativeScriptDocument.decode(stored, source);
      });
    } on DocumentTooLargeException {
      return const {};
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  Future<Uint8List?> _readOptionalAssetDocument(
    AtomicDocumentFile storage,
  ) async {
    try {
      return await storage.read();
    } on FileSystemException {
      return null;
    } on DocumentTooLargeException {
      return null;
    }
  }

  AtomicDocumentFile _nativeScriptStorage(Directory directory) => _storage(
    directory,
    fileName: CharacterNativeScriptDocument.fileName,
    maxBytes: CharacterNativeScriptDocument.maxDocumentBytes,
  );

  AtomicDocumentFile _offlineAssetStorage(Directory directory) => _storage(
    directory,
    fileName: CharacterOfflineAssetDocument.fileName,
    maxBytes: CharacterOfflineAssetDocument.maxDocumentBytes,
  );

  CharacterOrganizationStore get _organization => CharacterOrganizationStore(
    AtomicDocumentFile(
      fileName: organizationFileName,
      maxBytes: CharacterOrganizationMapper.maxBytes,
      documentsDirectory: _documentsDirectory,
    ),
  );

  @override
  Future<Map<String, CharacterOrganization>> loadOrganization() =>
      _organization.load();

  @override
  Future<CharacterOrganization> updateOrganization(
    String id, {
    bool? isFavorite,
    List<String>? tags,
  }) => _organization.update(id, isFavorite: isFavorite, tags: tags);

  Future<Directory> _root({bool create = false}) async {
    final documents = await _documentsDirectory();
    await _checkDirectory(documents);
    // 不把尾分隔符交给 lstat，避免目录链接被当作其目标目录。
    final root = Directory.fromUri(documents.uri.resolve(directoryName));
    if (create && await _type(root) == FileSystemEntityType.notFound) {
      await root.create();
    }
    await _checkDirectory(root, allowMissing: !create);
    return root;
  }

  Future<FileSystemEntityType> _type(Directory directory) =>
      FileSystemEntity.type(directory.path, followLinks: false);

  Future<void> _checkDirectory(
    Directory directory, {
    bool allowMissing = false,
  }) async {
    final type = await _type(directory);
    if (type != FileSystemEntityType.directory &&
        !(allowMissing && type == FileSystemEntityType.notFound)) {
      throw const FileSystemException('Invalid character directory');
    }
  }

  AtomicDocumentFile _storage(
    Directory directory, {
    String fileName = 'card.json',
    int? maxBytes,
  }) => AtomicDocumentFile(
    fileName: fileName,
    maxBytes: maxBytes,
    documentsDirectory: () async {
      await _checkDirectory(await _root());
      await _checkDirectory(directory);
      return directory;
    },
  );

  Future<T> _exclusive<T>(
    String id,
    Future<T> Function(Directory) action, {
    bool Function()? isCurrent,
  }) async {
    if (!_validId(id)) throw ArgumentError.value(id, 'id');
    late final Directory root;
    return AtomicDocumentFile(
      fileName: '$id.lock',
      maxBytes: 1,
      // Enter AtomicDocumentFile's drain tracking before resolving the path.
      documentsDirectory: () async => root = await _root(create: true),
    ).exclusive(() async {
      await _checkDirectory(root);
      if (isCurrent != null && !isCurrent()) {
        throw const CharacterSaveException(CharacterSaveIssue.unavailable);
      }
      final directory = Directory.fromUri(root.uri.resolve(id));
      await _checkDirectory(directory, allowMissing: true);
      return action(directory);
    });
  }

  @override
  Future<SavedCharacter> saveCard(
    CharacterCard draft, {
    CharacterCard? original,
  }) => _saveCard(draft, original: original);

  @override
  Future<SavedCharacter> saveCardGuarded(
    CharacterCard draft, {
    CharacterCard? original,
    required bool Function() isCurrent,
  }) => _saveCard(draft, original: original, isCurrent: isCurrent);

  @override
  Future<CharacterCard> saveExpression(
    String characterId,
    String expression,
    Uint8List image,
  ) async {
    final label = normalizeCharacterExpression(expression);
    final bytes = Uint8List.fromList(image);
    final extension = characterExpressionImageExtension(bytes);
    if (label == null || extension == null) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    return _editExpression(
      characterId,
      label: label,
      path: characterExpressionAssetPath(label, extension),
      image: bytes,
    );
  }

  @override
  Future<CharacterCard> removeExpression(
    String characterId,
    String expression,
  ) async {
    final label = normalizeCharacterExpression(expression);
    if (label == null) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    return _editExpression(characterId, label: label, path: null, image: null);
  }

  @override
  Future<Map<String, Uint8List>> loadExpressionSprites(
    String characterId,
  ) async {
    if (!_validId(characterId)) return const {};
    try {
      return await _exclusive<Map<String, Uint8List>>(characterId, (
        directory,
      ) async {
        if (await _type(directory) == FileSystemEntityType.notFound ||
            (await _removalState(directory))?.single == 49) {
          return const {};
        }
        final source = await _storage(directory).read();
        if (source == null) return const {};
        return _readExpressionSprites(directory, source);
      });
    } on FileSystemException {
      return const {};
    } on DocumentTooLargeException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  /// 表情图片存放在角色目录的独立子目录，不占用兼容渲染器的素材预算。
  Future<Map<String, Uint8List>> _readExpressionSprites(
    Directory directory,
    Uint8List source,
  ) async {
    final sprites = characterExpressionSpritesOf(
      jsonDecode(utf8.decode(source)) as Map<String, dynamic>,
    );
    if (sprites.isEmpty) return const {};
    final result = <String, Uint8List>{};
    for (final entry in sprites.entries) {
      final bytes = await _readExpressionFile(directory, entry.value);
      if (bytes != null) result[entry.key] = bytes;
    }
    return Map.unmodifiable(result);
  }

  Future<Uint8List?> _readExpressionFile(
    Directory directory,
    String path,
  ) async {
    try {
      final file = File.fromUri(directory.uri.resolve(path));
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final bytes = await file.readAsBytes();
      return isStaticCharacterOfflineImage(path, bytes) ? bytes : null;
    } on FileSystemException {
      return null;
    }
  }

  /// 先写图片再替换正文；替换失败时旧声明与旧图仍然一致。
  /// 删除时先移除声明，再清理图片，避免残留声明指向已删除的文件。
  Future<CharacterCard> _editExpression(
    String id, {
    required String label,
    required String? path,
    required Uint8List? image,
  }) => _exclusive(id, (directory) async {
    if (await _type(directory) == FileSystemEntityType.notFound ||
        (await _removalState(directory))?.single == 49) {
      throw const CharacterSaveException(CharacterSaveIssue.unavailable);
    }
    final source = await _readRequiredSource(directory);
    final edited = editCharacterExpressionDeclaration(
      source,
      label: label,
      path: path,
    );
    if (identical(edited.bytes, source) && edited.removedPaths.isEmpty) {
      return _withPortrait(decodeCharacterDocument(source, id: id), directory);
    }
    if (path != null && image != null) {
      final file = File.fromUri(directory.uri.resolve(path));
      await _checkDirectory(directory);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(image, flush: true);
    }
    await _storage(directory).replace(expected: source, next: edited.bytes);
    for (final removed in edited.removedPaths) {
      if (removed == path) continue;
      final file = File.fromUri(directory.uri.resolve(removed));
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    }
    return _withPortrait(
      decodeCharacterDocument(edited.bytes, id: id),
      directory,
    );
  });

  @override
  Future<SavedCharacter> saveCardWithPortrait(
    CharacterCard draft, {
    CharacterCard? original,
    required Uint8List portrait,
  }) {
    final bytes = Uint8List.fromList(portrait);
    if (!isStaticCharacterOfflineImage(_portraitFileName, bytes)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    return _saveCard(draft, original: original, portrait: bytes);
  }

  Future<SavedCharacter> _saveCard(
    CharacterCard draft, {
    CharacterCard? original,
    Uint8List? portrait,
    bool Function()? isCurrent,
  }) async {
    if (draft.source != TestCharacterSource.imported ||
        (original != null && original.source != TestCharacterSource.imported)) {
      throw const CharacterSaveException(CharacterSaveIssue.readOnly);
    }
    if (!_validId(draft.id) ||
        (original == null &&
            (_createdId.stringMatch(draft.id) != draft.id ||
                draft.hasLorebook)) ||
        (original != null && original.id != draft.id)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    try {
      return await _exclusive(draft.id, (directory) async {
        if (isCurrent != null && !isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        final exists = await _type(directory) == FileSystemEntityType.directory;
        if (exists != (original != null)) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        if (exists && (await _removalState(directory))?.single == 49) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        final source = exists ? await _storage(directory).read() : null;
        final baseline = source == null
            ? null
            : decodeCharacterDocument(source, id: draft.id);
        if (original != null &&
            (baseline == null || !sameEditableCharacter(original, baseline))) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        final next = editCharacterDocument(
          draft,
          source: source,
          baseline: baseline,
        );
        if (isCurrent != null && !isCurrent()) {
          throw const CharacterSaveException(CharacterSaveIssue.unavailable);
        }
        final decoded = decodeCharacterDocument(next, id: draft.id);
        if (!sameEditableCharacter(draft, decoded)) {
          throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
        }
        if (exists && portrait != null) {
          // 新头像先写入同目录临时文件；正文 CAS 成功后再替换，冲突时旧图不变。
          await _checkDirectory(directory);
          final pending = File.fromUri(
            directory.uri.resolve('.$_portraitFileName.pending'),
          );
          try {
            await pending.writeAsBytes(portrait, flush: true);
            await _storage(directory)
                .replace(expected: source, next: next, isCurrent: isCurrent);
            await pending.rename(_portrait(directory).path);
          } finally {
            if (await FileSystemEntity.type(pending.path, followLinks: false) ==
                FileSystemEntityType.file) {
              await pending.delete();
            }
          }
          return (
            card: decoded.withPortraitPath(_portrait(directory).path),
            added: false,
          );
        }
        final result = exists
            ? await _withPortrait(decoded, directory)
            : portrait == null
            ? decoded
            : decoded.withPortraitPath(_portrait(directory).path);
        if (exists) {
          if (isCurrent != null && !isCurrent()) {
            throw const CharacterSaveException(CharacterSaveIssue.unavailable);
          }
          await _storage(directory)
              .replace(expected: source, next: next, isCurrent: isCurrent);
        } else {
          final root = await _root();
          final staging = await root.createTemp('.card-');
          try {
            await _storage(staging).replace(expected: null, next: next);
            if (portrait != null) {
              await _portrait(staging).writeAsBytes(portrait, flush: true);
            }
            if (await _type(directory) != FileSystemEntityType.notFound) {
              throw const CharacterSaveException(CharacterSaveIssue.conflict);
            }
            if (isCurrent != null && !isCurrent()) {
              throw const CharacterSaveException(
                CharacterSaveIssue.unavailable,
              );
            }
            await staging.rename(directory.path);
          } finally {
            if (await _type(staging) == FileSystemEntityType.directory) {
              await staging.delete(recursive: true);
            }
          }
        }
        return (card: result, added: !exists);
      });
    } on DocumentConflictException {
      throw const CharacterSaveException(CharacterSaveIssue.conflict);
    }
  }

  AtomicDocumentFile _removalFile(Directory directory) => AtomicDocumentFile(
    fileName: removalFileName,
    maxBytes: 1,
    documentsDirectory: () async {
      await _checkDirectory(directory);
      return directory;
    },
  );

  /// 导入卡和本地新建卡都按原 ID 恢复；已有记录在角色锁内比较完整文档。
  @override
  Future<SavedCharacter> restoreCard(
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
        !isStaticCharacterOfflineImage(_portraitFileName, portrait)) {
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
        : !_sameDocumentBytes(currentState, state)) {
      throw const DocumentConflictException();
    }
    if (!_sameDocumentBytes(await _storage(directory).read(), source)) {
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
      final pending = File.fromUri(staging.uri.resolve(removalFileName));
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
        File.fromUri(directory.uri.resolve(removalFileName)).path,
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
        (_importId.stringMatch(card.id) == card.id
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

  @override
  Future<void> deleteImported(String id) async {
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

  @override
  Future<void> deleteImportedGuarded(
    String id, {
    required bool Function() isCurrent,
  }) => _deleteImported(id, isCurrent: isCurrent);

  @override
  Future<bool> withAvailableImported(
    String id,
    void Function(CharacterCard) action,
  ) => _exclusive(id, (directory) async {
    if (await _type(directory) == FileSystemEntityType.notFound) return false;
    if ((await _removalState(directory))?.single == 49) return false;
    action(await _readCard(directory, id));
    return true;
  });

  @override
  Future<List<CharacterCard>> loadImported() async {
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

  @override
  Future<List<CharacterCardSummary>> listCardSummaries() async {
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
      final memHit = _summaryCache[memKey];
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
      final cachedCard = _readCardCache[memKey];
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
    if (_summaryCache.length >= 256) {
      _summaryCache.remove(_summaryCache.keys.first);
    }
    _summaryCache[key] = _SummaryCacheEntry(
      size: size,
      modifiedMicros: modifiedMicros,
      name: name,
    );
  }

  @override
  Future<SavedCharacter> saveImport(CharacterImportDraft draft) async {
    final id = draft.card.id;
    if (_importId.stringMatch(id) != id) throw ArgumentError.value(id, 'id');
    return _exclusive(id, (destination) => _saveImport(draft, destination));
  }

  @override
  Future<SavedCharacter> saveImportGuarded(
    CharacterImportDraft draft, {
    required bool Function() isCurrent,
  }) async {
    final id = draft.card.id;
    if (_importId.stringMatch(id) != id) throw ArgumentError.value(id, 'id');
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
    final cached = _readCardCache[key];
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
      if (_readCardCache.length >= 64) {
        _readCardCache.remove(_readCardCache.keys.first);
      }
      _readCardCache[key] = _CardCacheEntry(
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
      File.fromUri(directory.uri.resolve(_portraitFileName));
}

final class _CardCacheEntry {
  const _CardCacheEntry({
    required this.length,
    required this.modifiedMicros,
    required this.portraitType,
    required this.portraitLength,
    required this.portraitModifiedMicros,
    required this.card,
  });

  final int length;
  final int modifiedMicros;
  final FileSystemEntityType portraitType;
  final int? portraitLength;
  final int? portraitModifiedMicros;
  final CharacterCard card;
}

final class _PublicDataCacheEntry {
  const _PublicDataCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.data,
  });
  final int size;
  final int modifiedMicros;
  final Map<String, Object?> data;
}

final class _PublicDocumentCacheEntry {
  const _PublicDocumentCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.bytes,
  });
  final int size;
  final int modifiedMicros;
  final Uint8List bytes;
}

final class _SummaryCacheEntry {
  const _SummaryCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.name,
  });
  final int size;
  final int modifiedMicros;
  final String name;
}

Future<Uint8List> _projectPublicDocumentAsync(
  Uint8List source,
  String characterId,
) => Isolate.run(
  () => projectCharacterPublicDocument(source, characterId: characterId),
);

final class _ProjectedDocumentCacheEntry {
  const _ProjectedDocumentCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.content,
  });
  final int size;
  final int modifiedMicros;
  final Map<String, Object?> content;
}

String _projectionFieldsHash(List<String> fields) {
  var hash = 0x811c9dc5;
  for (final field in fields) {
    for (final unit in field.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    hash ^= 0x1f;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

Map<String, Object?>? _projectDecodedMapFields(
  Object? decoded,
  List<String> fields,
) {
  if (decoded is! Map) return null;
  final projected = <String, Object?>{};
  for (final path in fields) {
    final segments = path.split('.');
    Object? cursor = decoded;
    var found = true;
    for (final segment in segments) {
      if (cursor is Map && cursor.containsKey(segment)) {
        cursor = cursor[segment];
      } else {
        found = false;
        break;
      }
    }
    if (!found) continue;
    var target = projected;
    for (var i = 0; i < segments.length - 1; i++) {
      final segment = segments[i];
      final existing = target[segment];
      if (existing is Map<String, Object?>) {
        target = existing;
      } else {
        final next = <String, Object?>{};
        target[segment] = next;
        target = next;
      }
    }
    target[segments.last] = cursor;
  }
  return projected;
}

Map<String, Object?>? _projectFieldsFromPublicBytes(
  Uint8List publicBytes,
  List<String> fields,
) => _projectDecodedMapFields(jsonDecode(utf8.decode(publicBytes)), fields);

Future<Map<String, Object?>?> _projectFieldsFromPublicBytesAsync(
  Uint8List publicBytes,
  List<String> fields,
) => Isolate.run(() => _projectFieldsFromPublicBytes(publicBytes, fields));

Map<String, Object?>? _projectPublicAndFields(
  Uint8List source,
  String characterId,
  List<String> fields,
) {
  final publicBytes = projectCharacterPublicDocument(
    source,
    characterId: characterId,
  );
  return _projectFieldsFromPublicBytes(publicBytes, fields);
}

Future<Map<String, Object?>?> _projectPublicAndFieldsAsync(
  Uint8List source,
  String characterId,
  List<String> fields,
) => Isolate.run(() => _projectPublicAndFields(source, characterId, fields));

Uint8List _prepareReplacedCardDocument({
  required Uint8List source,
  required Uint8List before,
  required Uint8List snapshot,
  required String characterId,
  required Uint8List? offlineAssets,
}) {
  final current = projectCharacterPublicDocument(
    source,
    characterId: characterId,
  );
  if (!sameCharacterPublicDocument(before, current)) {
    throw const CharacterSaveException(CharacterSaveIssue.conflict);
  }
  final next = replaceCharacterPublicDocument(
    source,
    snapshot,
    characterId: characterId,
    currentPublicDocument: current,
  );
  if (offlineAssets != null) {
    CharacterOfflineAssetDocument.decode(offlineAssets, next);
  }
  return next;
}

Future<Uint8List> _prepareReplacedCardDocumentAsync({
  required Uint8List source,
  required Uint8List before,
  required Uint8List snapshot,
  required String characterId,
  required Uint8List? offlineAssets,
}) => Isolate.run(
  () => _prepareReplacedCardDocument(
    source: source,
    before: before,
    snapshot: snapshot,
    characterId: characterId,
    offlineAssets: offlineAssets,
  ),
);

final class _VariableSnapshotCacheEntry {
  const _VariableSnapshotCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.generation,
    required this.snapshot,
  });
  final int size;
  final int modifiedMicros;
  final String generation;
  final VariableSnapshot snapshot;
}

/// 在独立 isolate 中提取公开数据。闭包必须是顶层函数的局部闭包，
/// 否则会连同仓库实例一起被发送，仓库持有的 Future 不可跨 isolate 传递。
Future<Map<String, Object?>?> _extractPublicDataAsync(Uint8List source) =>
    Isolate.run(() => _extractPublicData(source));

Map<String, Object?>? _extractPublicData(Uint8List source) {
  final root = jsonDecode(utf8.decode(source));
  if (root is! Map<String, dynamic>) return null;
  // 原生叙事卡不把保留扩展提供给酒馆脚本、正则和世界书适配器。
  if (root['format'] == 'nyxcard') return const {};
  final spec = root['spec'];
  final fields = (spec == 'chara_card_v2' || spec == 'chara_card_v3')
      ? root['data']
      : root;
  if (fields is! Map<String, dynamic>) return null;
  return <String, Object?>{
    if (fields['extensions'] is Map<String, dynamic>)
      'extensions': fields['extensions'],
    if (fields['character_book'] is Map<String, dynamic>)
      'character_book': fields['character_book'],
  };
}

/// 独立 isolate 解码角色离线素材侧车（跳过重复读取角色主文档与逐图魔数重检）。
Future<Map<String, Uint8List>> _decodeOfflineAssetBundleAsync(
  Uint8List stored,
) => Isolate.run(() => _decodeOfflineAssetBundleFast(stored));

Map<String, Uint8List> _decodeOfflineAssetBundleFast(Uint8List stored) {
  final raw = jsonDecode(utf8.decode(stored));
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('Invalid character offline asset bundle');
  }
  final result = <String, Uint8List>{};
  for (final entry in raw.entries) {
    final text = entry.value;
    if (text is! String) continue;
    final bytes = base64Decode(text);
    if (bytes.isNotEmpty) {
      result[entry.key] = bytes;
    }
  }
  return result;
}

const _asyncDocumentThresholdBytes = 64 * 1024;
const _asyncPrepareImportThresholdBytes = 16 * 1024;

Future<CharacterCard> _decodeCharacterDocumentAsync(
  Uint8List bytes,
  String id,
) => bytes.length >= _asyncDocumentThresholdBytes
    ? Isolate.run(() => decodeCharacterDocument(bytes, id: id))
    : Future.value(decodeCharacterDocument(bytes, id: id));

Future<Uint8List> _prepareImportDocumentAsync(Uint8List bytes, String id) =>
    bytes.length >= _asyncPrepareImportThresholdBytes
    ? Isolate.run(() => CharacterVariableDocument.prepareImport(bytes, id))
    : Future.value(CharacterVariableDocument.prepareImport(bytes, id));

Future<Uint8List> _encodeOfflineAssetsAsync(
  Uint8List source,
  Map<String, Uint8List> assets,
) => Isolate.run(() => CharacterOfflineAssetDocument.encode(assets, source));

Future<Uint8List?> _backfillOfflineAssetsAsync(
  Uint8List source,
  Uint8List? expected,
  Map<String, Uint8List> assets,
) => Isolate.run(() {
  final existing = expected == null
      ? const <String, Uint8List>{}
      : CharacterOfflineAssetDocument.decode(expected, source);
  final declared = CharacterOfflineAssetDocument.declaredPaths(source).toSet();
  final selection = CharacterOfflineAssetSelection();
  for (final entry in existing.entries) {
    selection.add(entry.key, entry.value);
  }
  for (final entry in assets.entries) {
    // 保留已有同路径素材；只补现存卡仍声明且放得下的缺项。
    if (declared.contains(entry.key) &&
        selection.canAdd(entry.key, entry.value.length) &&
        isUsableCharacterOfflineAsset(entry.key, entry.value)) {
      selection.add(entry.key, entry.value);
    }
  }
  final next = selection.toMap();
  if (next.length == existing.length) return null;
  return CharacterOfflineAssetDocument.encode(next, source);
});

Future<Uint8List?> _encodeEmptyNativeScriptFilesAsync(Uint8List source) =>
    source.length >= _asyncDocumentThresholdBytes
    ? Isolate.run(() => _encodeEmptyNativeScriptFiles(source))
    : Future.value(_encodeEmptyNativeScriptFiles(source));

Uint8List? _encodeEmptyNativeScriptFiles(Uint8List source) {
  if (CharacterNativeScriptDocument.blueprintOf(source) == null) return null;
  return CharacterNativeScriptDocument.encode(const {}, source);
}

Future<Uint8List> _encodeNativeScriptFilesAsync(
  Uint8List source,
  Map<String, Uint8List> files,
) => Isolate.run(() => CharacterNativeScriptDocument.encode(files, source));

Future<Uint8List?> _backfillNativeScriptFilesAsync(
  Uint8List source,
  Uint8List? expected,
  Map<String, Uint8List> files,
) => Isolate.run(() {
  final existing = expected == null
      ? const <String, Uint8List>{}
      : CharacterNativeScriptDocument.decode(expected, source);
  final script = CharacterNativeScriptDocument.blueprintOf(source);
  final selection = <String, Uint8List>{...existing};
  for (final entry in files.entries) {
    if (script?.files.contains(entry.key) ?? false) {
      selection.putIfAbsent(entry.key, () => entry.value);
    }
  }
  if (selection.length == existing.length) return null;
  return CharacterNativeScriptDocument.encode(selection, source);
});
