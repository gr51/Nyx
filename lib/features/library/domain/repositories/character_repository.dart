// 定义角色存取、可选离线图片及整理信息的数据契约。
import 'dart:typed_data';

import '../models/character_card.dart';
import '../models/character_export.dart';
import '../models/character_import_draft.dart';
import '../models/character_organization.dart';

abstract interface class CharacterRepository {
  Future<List<CharacterCard>> loadImported();
  Future<void> deleteImported(String id);

  /// Runs a synchronous admission action under the same lock as edits/removal.
  /// Returns false for missing or removed cards, throws for unreadable state.
  Future<bool> withAvailableImported(String id, void Function(CharacterCard) action);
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

/// Optional capability; repositories that only export JSON need not implement it.
abstract interface class CharacterFormatExportRepository {
  Future<CharacterExportResult> exportCardAs(
    CharacterCard card,
    CharacterExportFormat format,
  );
}

/// 返回指定角色的托管图与字体；键是相对逻辑名，不是本地文件路径。
/// 不加 `character/` 前缀；托管头像另外以 `portrait.png` 提供。
abstract interface class CharacterOfflineAssetRepository {
  Future<Map<String, Uint8List>> loadOfflineAssets(String characterId);
}

typedef SavedCharacter = ({CharacterCard card, bool added});

enum CharacterSaveIssue { invalidDraft, readOnly, conflict, unavailable }

final class CharacterSaveException implements Exception {
  const CharacterSaveException(this.issue);
  final CharacterSaveIssue issue;
}
