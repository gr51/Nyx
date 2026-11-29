// 在后台解析大角色卡的内嵌世界书，并按角色身份收编到资源目录。
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/character_worldbook.dart';
import 'resource_catalog_work.dart';
import 'st_worldbook_importer.dart';

final class CharacterWorldbookAdopter {
  const CharacterWorldbookAdopter(this._catalog);

  final ResourceCatalogRepository _catalog;

  /// Saves the worldbook [cardDocument], a card's JSON, carries as the own
  /// worldbook of the character [characterId]. A book the catalog already
  /// has under that identity is left as it is, edits included. False when
  /// the book could not be read or saved.
  Future<bool> adopt({
    required String characterId,
    required String characterName,
    required List<int> cardDocument,
  }) async {
    final id = characterWorldbookId(characterId);
    if (id == null) return false;
    try {
      if (await _has(id)) return true;
      final book = await _parseCardBook(
        cardDocument,
        name: '$characterName 的世界书',
        id: id,
      );
      await _catalog.create(book);
      return true;
    } on ResourceImportException {
      return false;
    } on ResourceCatalogException catch (error) {
      if (error.issue != ResourceCatalogIssue.conflict) return false;
      // Another import of the same card may have saved it in the meantime.
      try {
        return await _has(id);
      } on ResourceCatalogException {
        return false;
      }
    }
  }

  Future<bool> _has(String id) async =>
      (await _catalog.load()).worldbooks.any((book) => book.id == id);
}

Future<Worldbook> _parseCardBook(
  List<int> document, {
  required String name,
  required String id,
}) => runResourceCatalogWork(
  document.length,
  () => importStCharacterWorldbook(document, name: name, id: id),
);
