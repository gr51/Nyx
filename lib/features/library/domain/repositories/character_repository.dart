// 定义角色存取、可选离线图片及整理信息的数据契约。
import 'dart:typed_data';

import '../models/character_card.dart';
import '../models/character_export.dart';
import '../models/character_import_draft.dart';
import '../models/character_organization.dart';
import '../models/nyx_card_native_blueprint.dart';

abstract interface class CharacterRepository {
  Future<List<CharacterCard>> loadImported();
  Future<void> deleteImported(String id);

  /// Runs a synchronous admission action under the same lock as edits/removal.
  /// Returns false for missing or removed cards, throws for unreadable state.
  Future<bool> withAvailableImported(
    String id,
    void Function(CharacterCard) action,
  );
  Future<SavedCharacter> saveImport(CharacterImportDraft draft);
  Future<SavedCharacter> saveCard(
    CharacterCard draft, {
    CharacterCard? original,
  });
  Future<Map<String, CharacterOrganization>> loadOrganization();
  Future<CharacterOrganization> updateOrganization(
    String id, {
    bool? isFavorite,
    List<String>? tags,
  });
  Future<CharacterExportResult> exportCard(CharacterCard card);
}

/// 可选的本地角色卡恢复能力，同时支持新建卡和导入卡。
abstract interface class RestorableCharacterRepository {
  /// 按原 ID 恢复完整卡片文档；同 ID 正文、变量身份或修订不一致时抛出 conflict。
  /// 缺少变量围栏的旧快照只与尚未发生变量写入的 revision=0 记录兼容。
  /// 已删除记录只重新激活，并补齐仍声明的缺失托管素材；相同活跃记录重试不写入。
  /// 记录不存在时原子发布快照，返回值 added 表示此次是否恢复可见性。
  Future<SavedCharacter> restoreCard(
    String id,
    Uint8List sourceDocument, {
    Uint8List? portraitBytes,
    Map<String, Uint8List> offlineAssets = const {},
  });
}

/// 可选能力：在同一次角色写入中保存编辑内容并替换托管头像。
/// [portrait] 必须是已校验的静态图片字节；新建卡同样适用。
abstract interface class CharacterPortraitEditRepository {
  Future<SavedCharacter> saveCardWithPortrait(
    CharacterCard draft, {
    CharacterCard? original,
    required Uint8List portrait,
  });
}

/// 可选能力：单独增删角色表情立绘，图片写入托管离线素材并保留卡片声明。
/// [image] 必须是已校验的静态图片字节；[expression] 已是规范化标签。
abstract interface class CharacterExpressionEditRepository {
  Future<CharacterCard> saveExpression(
    String characterId,
    String expression,
    Uint8List image,
  );
  Future<CharacterCard> removeExpression(String characterId, String expression);
}

/// 读取角色的表情立绘字节；键为规范化标签，不支持时返回空映射。
abstract interface class CharacterExpressionSpriteRepository {
  Future<Map<String, Uint8List>> loadExpressionSprites(String characterId);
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

/// Optional bounded read of public card metadata for compatibility consumers.
/// Implementations return only the public `extensions` and `character_book`
/// fields; catalog reads must continue to use scalar [CharacterCard] data.
abstract interface class CharacterPublicDataRepository {
  Future<Map<String, Object?>?> loadPublicData(String characterId);
}

/// 单独读取经信封校验的原生声明，不向酒馆兼容消费者公开保留扩展。
abstract interface class CharacterNativeBlueprintRepository {
  Future<NyxCardNativeBlueprint?> loadNativeBlueprint(String characterId);
}

typedef SavedCharacter = ({CharacterCard card, bool added});

enum CharacterSaveIssue { invalidDraft, readOnly, conflict, unavailable }

final class CharacterSaveException implements Exception {
  const CharacterSaveException(this.issue);
  final CharacterSaveIssue issue;
}
