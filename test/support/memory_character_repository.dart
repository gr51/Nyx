// 提供测试用内存角色仓库，记录保存次数并模拟重复导入与保存失败。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

final class MemoryCharacterRepository implements CharacterRepository {
  final cards = <String, CharacterCard>{};
  int saveAttempts = 0;
  bool failSave = false;
  String? portraitPath;

  @override
  Future<List<CharacterCard>> loadImported() async => cards.values.toList();

  @override
  Future<SavedCharacter> saveImport(CharacterImportDraft draft) async {
    saveAttempts++;
    if (failSave) throw const FormatException('test save failure');
    final existing = cards[draft.card.id];
    if (existing != null) return (card: existing, added: false);
    final path = portraitPath;
    final card = draft.portraitBytes != null && path != null
        ? draft.card.withPortraitPath(path)
        : draft.card;
    cards[card.id] = card;
    return (card: card, added: true);
  }
}
