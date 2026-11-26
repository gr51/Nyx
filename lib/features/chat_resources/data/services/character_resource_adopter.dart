// 独立收编已保存角色携带的世界书和正则，分别报告丢失且不回滚角色。
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

import '../../domain/models/character_resource_adoption.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'character_regex_adopter.dart';
import 'character_worldbook_adopter.dart';

typedef AdoptCharacterResource = Future<bool> Function({
  required String characterId,
  required String characterName,
  required List<int> cardDocument,
});

final class CharacterResourceAdopter {
  CharacterResourceAdopter(ResourceCatalogRepository catalog)
    : worldbook = CharacterWorldbookAdopter(catalog).adopt,
      regex = CharacterRegexAdopter(catalog).adopt;

  const CharacterResourceAdopter.withAdopters({
    required this.worldbook,
    required this.regex,
  });

  final AdoptCharacterResource worldbook;
  final AdoptCharacterResource regex;

  Future<CharacterResourceAdoption> adopt(CharacterImportDraft draft) async {
    var worldbookLost = false;
    if (draft.card.hasLorebook) {
      worldbookLost = !await _attempt(worldbook, draft);
    }
    final regexLost = !await _attempt(regex, draft);
    return (worldbookLost: worldbookLost, regexLost: regexLost);
  }

  Future<bool> _attempt(
    AdoptCharacterResource adopter,
    CharacterImportDraft draft,
  ) async {
    try {
      return await adopter(
        characterId: draft.card.id,
        characterName: draft.card.name,
        cardDocument: draft.sourceDocument,
      );
    } catch (_) {
      return false;
    }
  }
}
