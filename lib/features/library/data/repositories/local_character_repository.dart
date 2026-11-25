// 在应用文档目录中加载和保存导入角色卡及头像，并避免重复导入。
import 'dart:io';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import '../../domain/models/character_organization.dart';
import '../../domain/repositories/character_repository.dart';
import '../services/character_card_decoder.dart';
import '../services/character_organization_mapper.dart';
import '../services/character_organization_store.dart';

final class LocalCharacterRepository implements CharacterRepository {
  const LocalCharacterRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
  });

  static final _importId = RegExp(r'^import-[0-9a-f]{64}$');
  final Future<Directory> Function() _documentsDirectory;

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

  Future<Directory> _root() async {
    final documents = await _documentsDirectory();
    return Directory.fromUri(documents.uri.resolve('characters-v1/'));
  }

  @override
  Future<List<CharacterCard>> loadImported() async {
    final root = await _root();
    if (!await root.exists()) return const [];
    final cards = <CharacterCard>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final parts = entity.uri.pathSegments;
      final id = parts[parts.length - 2];
      if (_importId.hasMatch(id)) cards.add(await _readCard(entity, id));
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
    if (!_importId.hasMatch(id)) throw ArgumentError.value(id, 'id');
    final root = await _root();
    await root.create(recursive: true);
    final destination = Directory.fromUri(root.uri.resolve('$id/'));
    if (await destination.exists()) {
      return (card: await _readCard(destination, id), added: false);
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
    final document = _document(directory);
    if (await document.length() > maxCardDocumentBytes) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    final card = decodeCharacterDocument(await document.readAsBytes(), id: id);
    final portrait = _portrait(directory);
    return await portrait.exists()
        ? card.withPortraitPath(portrait.path)
        : card;
  }

  File _document(Directory directory) =>
      File.fromUri(directory.uri.resolve('card.json'));

  File _portrait(Directory directory) =>
      File.fromUri(directory.uri.resolve('portrait.png'));
}
