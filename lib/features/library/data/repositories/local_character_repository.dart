// 在应用文档目录中加载和保存导入角色卡及头像，并避免重复导入。
import 'dart:io';
import 'dart:typed_data';

import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import '../../domain/models/character_organization.dart';
import '../../domain/repositories/character_repository.dart';
import '../services/character_card_decoder.dart';
import '../services/character_card_encoder.dart';
import '../services/character_card_document_editor.dart';
import '../services/character_organization_mapper.dart';
import '../services/character_organization_store.dart';

final class LocalCharacterRepository implements CharacterRepository {
  const LocalCharacterRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this._saveDocument = saveLocalDocument,
  });

  static final _importId = RegExp(r'^import-[0-9a-f]{64}$');
  static final _createdId = RegExp(r'^[0-9a-f]{32}$');
  bool _validId(String id) => _importId.stringMatch(id) == id ||
      _createdId.stringMatch(id) == id;
  final Future<Directory> Function() _documentsDirectory;
  final SaveLocalDocument _saveDocument;

  @override
  Future<CharacterExportResult> exportCard(CharacterCard card) async {
    if (card.source == TestCharacterSource.test) {
      throw const CharacterExportException(
        CharacterExportIssue.unsupportedSource,
      );
    }
    final source = card.source == TestCharacterSource.imported
        ? await _readExportSource(card.id)
        : null;
    final document = encodeCharacterCardExport(card, sourceDocument: source);
    try {
      final result = await _saveDocument(
        suggestedName: document.suggestedName,
        mimeType: 'application/json',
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

  Future<Uint8List> _readExportSource(String id) async {
    if (!_validId(id)) {
      throw const CharacterExportException(CharacterExportIssue.invalidCard);
    }
    try {
      final documents = await _documentsDirectory();
      final root = Directory.fromUri(documents.uri.resolve('characters-v1/'));
      final directory = Directory.fromUri(root.uri.resolve('$id/'));
      for (final folder in [documents, root, directory]) {
        final type = await FileSystemEntity.type(
          folder.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) {
          throw const CharacterExportException(
            CharacterExportIssue.missingSource,
          );
        }
        if (type != FileSystemEntityType.directory) {
          throw const CharacterExportException(
            CharacterExportIssue.unreadableSource,
          );
        }
      }
      final document = _document(directory);
      final type = await FileSystemEntity.type(
        document.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        throw const CharacterExportException(
          CharacterExportIssue.missingSource,
        );
      }
      if (type != FileSystemEntityType.file) {
        throw const CharacterExportException(
          CharacterExportIssue.unreadableSource,
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in document.openRead(
        0,
        maxCardDocumentBytes + 1,
      )) {
        if (chunk.length > maxCardDocumentBytes - bytes.length) {
          throw const CharacterExportException(CharacterExportIssue.tooLarge);
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } on CharacterExportException {
      rethrow;
    } on Exception {
      throw const CharacterExportException(
        CharacterExportIssue.unreadableSource,
      );
    }
  }

  CharacterOrganizationStore get _organization => CharacterOrganizationStore(
    AtomicDocumentFile(
      fileName: 'nyx-character-organization.json',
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
    final root = Directory.fromUri(documents.uri.resolve('characters-v1/'));
    if (create && await _type(root) == FileSystemEntityType.notFound) {
      await root.create();
    }
    await _checkDirectory(root, allowMissing: !create);
    return root;
  }

  Future<FileSystemEntityType> _type(Directory directory) =>
      FileSystemEntity.type(directory.path, followLinks: false);

  Future<void> _checkDirectory(Directory directory, {bool allowMissing = false}) async {
    final type = await _type(directory);
    if (type != FileSystemEntityType.directory &&
        !(allowMissing && type == FileSystemEntityType.notFound)) {
      throw const FileSystemException('Invalid character directory');
    }
  }

  AtomicDocumentFile _storage(Directory directory) => AtomicDocumentFile(
    fileName: 'card.json', maxBytes: maxCardDocumentBytes,
    documentsDirectory: () async {
      await _checkDirectory(await _root());
      await _checkDirectory(directory);
      return directory;
    },
  );

  Future<T> _exclusive<T>(String id, Future<T> Function(Directory) action) async {
    if (!_validId(id)) throw ArgumentError.value(id, 'id');
    final root = await _root(create: true);
    return AtomicDocumentFile(
      fileName: '$id.lock', maxBytes: 1,
      documentsDirectory: () async => root,
    ).exclusive(() async {
      await _checkDirectory(root);
      final directory = Directory.fromUri(root.uri.resolve('$id/'));
      await _checkDirectory(directory, allowMissing: true);
      return action(directory);
    });
  }

  @override
  Future<SavedCharacter> saveCard(CharacterCard draft, {CharacterCard? original}) async {
    if (draft.source != TestCharacterSource.imported ||
        (original != null && original.source != TestCharacterSource.imported)) {
      throw const CharacterSaveException(CharacterSaveIssue.readOnly);
    }
    if (!_validId(draft.id) ||
        (original == null && (_createdId.stringMatch(draft.id) != draft.id || draft.hasLorebook)) ||
        (original != null && original.id != draft.id)) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    try {
      return await _exclusive(draft.id, (directory) async {
        final exists = await _type(directory) == FileSystemEntityType.directory;
        if (exists != (original != null)) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        if (exists && (await _removalState(directory))?.single == 49) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        final source = exists ? await _storage(directory).read() : null;
        final baseline = source == null ? null : decodeCharacterDocument(source, id: draft.id);
        if (original != null && (baseline == null || !sameEditableCharacter(original, baseline))) {
          throw const CharacterSaveException(CharacterSaveIssue.conflict);
        }
        final next = editCharacterDocument(draft, source: source, baseline: baseline);
        final decoded = decodeCharacterDocument(next, id: draft.id);
        if (!sameEditableCharacter(draft, decoded)) {
          throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
        }
        final result = exists ? await _withPortrait(decoded, directory) : decoded;
        if (exists) {
          await _storage(directory).replace(expected: source, next: next);
        } else {
          final root = await _root();
          final staging = await root.createTemp('.card-');
          try {
            await _storage(staging).replace(expected: null, next: next);
            if (await _type(directory) != FileSystemEntityType.notFound) {
              throw const CharacterSaveException(CharacterSaveIssue.conflict);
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
    fileName: 'library-removal.json', maxBytes: 1,
    documentsDirectory: () async { await _checkDirectory(directory); return directory; },
  );

  Future<Uint8List?> _removalState(Directory directory) async {
    final bytes = await _removalFile(directory).read();
    if (bytes != null && (bytes.length != 1 || (bytes.single != 48 && bytes.single != 49))) {
      throw const FormatException('Invalid character removal state');
    }
    return bytes;
  }

  @override
  Future<void> deleteImported(String id) => _exclusive(id, (directory) async {
    await _checkDirectory(directory);
    final state = await _removalState(directory);
    if (state?.single == 49) return;
    if (await _storage(directory).read() == null) {
      throw const FileSystemException('Missing character document');
    }
    await _removalFile(directory).replace(expected: state, next: Uint8List.fromList([49]));
  });

  @override
  Future<bool> withAvailableImported(String id, void Function(CharacterCard) action) =>
      _exclusive(id, (directory) async {
        if (await _type(directory) == FileSystemEntityType.notFound) return false;
        if ((await _removalState(directory))?.single == 49) return false;
        action(await _readCard(directory, id));
        return true;
      });

  @override
  Future<List<CharacterCard>> loadImported() async {
    final root = await _root();
    if (!await root.exists()) return const [];
    final cards = <CharacterCard>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (!_validId(id)) continue;
      await withAvailableImported(id, cards.add);
    }
    cards.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    return List.unmodifiable(cards);
  }

  @override
  Future<SavedCharacter> saveImport(CharacterImportDraft draft) async {
    final id = draft.card.id;
    if (_importId.stringMatch(id) != id) throw ArgumentError.value(id, 'id');
    return _exclusive(id, (destination) => _saveImport(draft, destination));
  }

  Future<SavedCharacter> _saveImport(CharacterImportDraft draft, Directory destination) async {
    final id = draft.card.id;
    final root = await _root();
    if (await destination.exists()) {
      final state = await _removalState(destination);
      final card = await _readCard(destination, id);
      final removed = state?.single == 49;
      if (removed) {
        await _removalFile(destination).replace(expected: state, next: Uint8List.fromList([48]));
      }
      return (card: card, added: removed);
    }

    // Publish a complete directory only after both files have been written.
    final staging = await root.createTemp('.import-');
    try {
      await _document(staging).writeAsBytes(draft.sourceDocument, flush: true);
      final portrait = draft.portraitBytes;
      if (portrait != null) {
        await _portrait(staging).writeAsBytes(portrait, flush: true);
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

  Future<CharacterCard> _readCard(Directory directory, String id) async {
    final bytes = await _storage(directory).read();
    if (bytes == null) {
      throw const CharacterImportException(CharacterImportIssue.invalidCard);
    }
    return _withPortrait(decodeCharacterDocument(bytes, id: id), directory);
  }

  Future<CharacterCard> _withPortrait(CharacterCard card, Directory directory) async {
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
      File.fromUri(directory.uri.resolve('portrait.png'));
}
