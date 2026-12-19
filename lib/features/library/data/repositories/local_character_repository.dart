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
import 'package:nyx/domain/models/trash_item.dart';
import 'package:nyx/domain/repositories/trash_repository.dart';

import '../../../memory/data/repositories/local_memory_repository.dart';
import '../../../memory/data/repositories/sqlite_memory_vector_repository.dart';
import '../../../memory/domain/services/memory_vector_indexer.dart';
import '../../../plugins/data/repositories/local_plugin_session_state_repository.dart';
import '../../../stories/data/repositories/local_chat_session_repository.dart';
import '../../../stories/domain/models/chat_session.dart';
import '../../../stories/domain/models/chat_session_failure.dart';
import '../../../stories/domain/services/variable_document_owner.dart';
import '../../../stories/domain/models/variable_address.dart';
import '../../../stories/domain/models/variable_snapshot.dart';
import '../../../stories/domain/models/variable_values.dart';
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

part 'local_character_cache_entries.dart';
part 'local_character_export.dart';
part 'local_character_documents.dart';
part 'local_character_restore_delete.dart';
part 'local_character_import_summary.dart';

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
    final varSidecar = File.fromUri(
      directory.uri.resolve('.card-vars.json'),
    );
    try {
      if (await varSidecar.exists()) {
        final raw = await varSidecar.readAsString();
        final parsed = jsonDecode(raw);
        if (parsed is Map &&
            parsed['schema'] == 2 &&
            parsed['size'] == stat.size &&
            parsed['modifiedMicros'] == stat.modified.microsecondsSinceEpoch &&
            parsed['generation'] is String &&
            parsed['revision'] is int &&
            parsed['values'] is Map) {
          final generation = parsed['generation'] as String;
          final revision = parsed['revision'] as int;
          final values = VariableValues(
            (parsed['values'] as Map).cast<String, Object?>(),
          );
          final snapshot = VariableSnapshot.fromValues(
            revision: revision,
            values: {VariableAddress.character(id): values},
          );
          if (_variableSnapshotCache.length >= 32) {
            _variableSnapshotCache.remove(_variableSnapshotCache.keys.first);
          }
          _variableSnapshotCache[key] = _VariableSnapshotCacheEntry(
            size: stat.size,
            modifiedMicros: stat.modified.microsecondsSinceEpoch,
            generation: generation,
            snapshot: snapshot,
          );
          return (generation: generation, snapshot: snapshot);
        }
      }
    } catch (_) {
      // 变量旁路缓存损坏或不可读时静默回退到主文档解码。
    }
    final source = await _storage(directory).read();
    if (source == null) return null;
    final decoded = source.length >= 64 * 1024
        ? await _decodeVariableDocumentAsync(source, id)
        : _decodeVariableDocument(source, id);
    final snapshot = VariableSnapshot.fromValues(
      revision: decoded.revision,
      values: {VariableAddress.character(id): VariableValues(decoded.values)},
    );
    if (_variableSnapshotCache.length >= 32) {
      _variableSnapshotCache.remove(_variableSnapshotCache.keys.first);
    }
    _variableSnapshotCache[key] = _VariableSnapshotCacheEntry(
      size: stat.size,
      modifiedMicros: stat.modified.microsecondsSinceEpoch,
      generation: decoded.generation,
      snapshot: snapshot,
    );
    try {
      final tmp = File.fromUri(directory.uri.resolve('.card-vars.tmp'));
      await tmp.writeAsString(
        jsonEncode({
          'schema': 2,
          'size': stat.size,
          'modifiedMicros': stat.modified.microsecondsSinceEpoch,
          'generation': decoded.generation,
          'revision': decoded.revision,
          'values': decoded.values,
        }),
        flush: false,
      );
      await tmp.rename(varSidecar.path);
    } catch (_) {
      // 旁路缓存写入失败不影响主流程返回。
    }
    return (generation: decoded.generation, snapshot: snapshot);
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
  ) => _exportCardAs(card, format);

  @override
  Future<Map<String, Uint8List>> loadOfflineAssets(String characterId) =>
      _loadOfflineAssets(characterId);

  @override
  Future<Map<String, Object?>?> loadPublicData(String characterId) =>
      _loadPublicData(characterId);

  @override
  Future<Uint8List?> readCardSourceDocument(String characterId) =>
      _readCardSourceDocument(characterId);

  @override
  Future<Uint8List?> readCardDocument(String characterId) =>
      _readCardDocument(characterId);

  @override
  Future<Map<String, Object?>?> readCardDocumentProjection(
    String characterId,
    List<String> fields,
  ) => _readCardDocumentProjection(characterId, fields);

  @override
  Future<({int length, int modifiedMicros})?> readCardDocumentStat(
    String characterId,
  ) => _readCardDocumentStat(characterId);

  @override
  Future<Uint8List?> readCardPortrait(String characterId) =>
      _readCardPortrait(characterId);

  @override
  Future<SavedCharacter> replaceCardDocument(
    String characterId,
    Uint8List document, {
    required Uint8List expected,
    Uint8List? portrait,
    required bool Function() isCurrent,
  }) => _replaceCardDocument(
    characterId,
    document,
    expected: expected,
    portrait: portrait,
    isCurrent: isCurrent,
  );

  static final _blueprintCache =
      <String, ({int modifiedMicros, int size, NyxCardNativeBlueprint? value})>{};

  @override
  Future<NyxCardNativeBlueprint?> loadNativeBlueprint(String characterId) =>
      _loadNativeBlueprint(characterId);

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
  }) => _restoreCard(
    id,
    sourceDocument,
    portraitBytes: portraitBytes,
    offlineAssets: offlineAssets,
    nativeScriptFiles: nativeScriptFiles,
  );

  @override
  Future<void> deleteImported(String id) => _deleteImportedPublic(id);

  @override
  Future<void> deleteImportedGuarded(
    String id, {
    required bool Function() isCurrent,
  }) => _deleteImportedGuarded(id, isCurrent: isCurrent);

  @override
  Future<bool> withAvailableImported(
    String id,
    void Function(CharacterCard card) action,
  ) => _withAvailableImported(id, action);

  @override
  Future<List<CharacterCard>> loadImported() => _loadImported();

  @override
  Future<List<CharacterCardSummary>> listCardSummaries() =>
      _listCardSummaries();

  @override
  Future<SavedCharacter> saveImport(CharacterImportDraft draft) =>
      _saveImportPublic(draft);

  @override
  Future<SavedCharacter> saveImportGuarded(
    CharacterImportDraft draft, {
    required bool Function() isCurrent,
  }) => _saveImportGuarded(draft, isCurrent: isCurrent);
}

Future<Object?> _jsonDecodeAsync(String raw) =>
    Isolate.run(() => jsonDecode(raw));

Future<({String generation, int revision, Map<String, Object?> values})>
_decodeVariableDocumentAsync(Uint8List source, String id) =>
    Isolate.run(() => _decodeVariableDocument(source, id));

({String generation, int revision, Map<String, Object?> values})
_decodeVariableDocument(Uint8List source, String id) {
  final doc = CharacterVariableDocument.decode(source, id);
  return (
    generation: doc.generation,
    revision: doc.revision,
    values: doc.values.entries,
  );
}
