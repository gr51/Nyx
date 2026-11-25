// 提供测试用内存角色仓库，记录保存次数并模拟重复导入与保存失败。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/character_organization.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

final class MemoryCharacterRepository implements CharacterRepository {
  final cards = <String, CharacterCard>{};
  int saveAttempts = 0;
  bool failSave = false;
  String? portraitPath;
  final organization = <String, CharacterOrganization>{};
  bool failOrganizationLoad = false;
  bool failOrganizationSave = false;
  Future<void>? organizationSaveGate;

  @override
  Future<Map<String, CharacterOrganization>> loadOrganization() async {
    if (failOrganizationLoad) throw const FormatException('test load failure');
    return Map.of(organization);
  }

  @override
  Future<CharacterOrganization> updateOrganization(
    String id, {
    bool? isFavorite,
    List<String>? tags,
  }) async {
    await organizationSaveGate;
    if (failOrganizationSave) throw const FormatException('test save failure');
    final next = (organization[id] ?? CharacterOrganization()).copyWith(
      isFavorite: isFavorite,
      tags: tags,
    );
    organization[id] = next;
    return next;
  }

  int exportAttempts = 0;
  CharacterCard? exportedCard;
  Future<CharacterExportResult> Function(CharacterCard)? onExport;

  @override
  Future<CharacterExportResult> exportCard(CharacterCard card) async {
    exportAttempts++;
    exportedCard = card;
    return await onExport?.call(card) ?? CharacterExportResult.cancelled;
  }

  @override
  Future<List<CharacterCard>> loadImported() async => cards.values.where((card) => !removed.contains(card.id)).toList();

  final removed = <String>{};
  Future<void>? admissionGate;
  @override
  Future<void> deleteImported(String id) async {
    if (failSave || !cards.containsKey(id)) throw const FormatException('test removal failure');
    removed.add(id);
  }
  @override
  Future<bool> withAvailableImported(String id, void Function(CharacterCard) action) async {
    await admissionGate;
    final card = cards[id];
    if (card == null || removed.contains(id)) return false;
    action(card);
    return true;
  }

  @override
  Future<SavedCharacter> saveCard(CharacterCard draft, {CharacterCard? original}) async {
    saveAttempts++;
    if (failSave) throw const FormatException('test save failure');
    if (cards.containsKey(draft.id) != (original != null)) {
      throw const CharacterSaveException(CharacterSaveIssue.conflict);
    }
    cards[draft.id] = draft.frozen();
    return (card: cards[draft.id]!, added: original == null);
  }

  @override
  Future<SavedCharacter> saveImport(CharacterImportDraft draft) async {
    saveAttempts++;
    if (failSave) throw const FormatException('test save failure');
    final existing = cards[draft.card.id];
    if (existing != null) return (card: existing, added: removed.remove(existing.id));
    final path = portraitPath;
    final card = draft.portraitBytes != null && path != null
        ? draft.card.withPortraitPath(path)
        : draft.card;
    cards[card.id] = card;
    return (card: card, added: true);
  }
}
