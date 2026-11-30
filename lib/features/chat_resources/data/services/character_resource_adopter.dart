// 仅收编旧角色卡的酒馆世界书和正则，原生卡扩展及引用不进入兼容收编。
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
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
    if (draft.card.format == CharacterCardFormat.nyxCard) {
      return (worldbookLost: false, regexLost: false);
    }
    // 以原始文档再次约束入口，避免模型格式与信封不一致时误收编扩展。
    if (!_isLegacyCardDocument(draft)) {
      return (worldbookLost: draft.card.hasLorebook, regexLost: true);
    }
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

bool _isLegacyCardDocument(CharacterImportDraft draft) {
  try {
    final card = decodeCharacterDocument(
      draft.sourceDocument,
      id: draft.card.id,
    );
    return card.format != CharacterCardFormat.nyxCard &&
        card.format == draft.card.format;
  } on CharacterImportException {
    return false;
  }
}
