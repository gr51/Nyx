// 定义导入角色的加载与保存接口，以及保存结果的数据契约。
import '../models/character_card.dart';
import '../models/character_import_draft.dart';

abstract interface class CharacterRepository {
  Future<List<CharacterCard>> loadImported();
  Future<SavedCharacter> saveImport(CharacterImportDraft draft);
}

typedef SavedCharacter = ({CharacterCard card, bool added});
