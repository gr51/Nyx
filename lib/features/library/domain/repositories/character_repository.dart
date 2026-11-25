// 定义导入角色与独立整理信息的读写接口，以及保存结果的数据契约。
import '../models/character_card.dart';
import '../models/character_export.dart';
import '../models/character_import_draft.dart';
import '../models/character_organization.dart';

abstract interface class CharacterRepository {
  Future<List<CharacterCard>> loadImported();
  Future<SavedCharacter> saveImport(CharacterImportDraft draft);
  Future<SavedCharacter> saveCard(CharacterCard draft, {CharacterCard? original});
  Future<Map<String, CharacterOrganization>> loadOrganization();
  Future<CharacterOrganization> updateOrganization(
    String id, {
    bool? isFavorite,
    List<String>? tags,
  });
  Future<CharacterExportResult> exportCard(CharacterCard card);
}

typedef SavedCharacter = ({CharacterCard card, bool added});

enum CharacterSaveIssue { invalidDraft, readOnly, conflict, unavailable }

final class CharacterSaveException implements Exception {
  const CharacterSaveException(this.issue);
  final CharacterSaveIssue issue;
}
