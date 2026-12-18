// 定义角色文档、托管素材、原生脚本、恢复与整理信息的数据契约。
import 'dart:typed_data';

import 'package:nyx/domain/models/plugin_rpc_error.dart';

import '../models/character_card.dart';
import '../models/character_export.dart';
import '../models/character_import_draft.dart';
import '../models/character_organization.dart';
import '../models/nyx_card_native_blueprint.dart';

abstract interface class CharacterRepository {
  Future<List<CharacterCard>> loadImported();
  Future<void> deleteImported(String id);

  /// The operation must check the supplied lease while holding the destination lock
  /// immediately before publishing its final document change.
  Future<void> deleteImportedGuarded(
    String id, {
    required bool Function() isCurrent,
  });

  /// Runs a synchronous admission action under the same lock as edits/removal.
  /// Returns false for missing or removed cards, throws for unreadable state.
  Future<bool> withAvailableImported(
    String id,
    void Function(CharacterCard) action,
  );
  Future<SavedCharacter> saveImport(CharacterImportDraft draft);
  Future<SavedCharacter> saveImportGuarded(
    CharacterImportDraft draft, {
    required bool Function() isCurrent,
  });
  Future<SavedCharacter> saveCard(
    CharacterCard draft, {
    CharacterCard? original,
  });
  Future<SavedCharacter> saveCardGuarded(
    CharacterCard draft, {
    CharacterCard? original,
    required bool Function() isCurrent,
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
    Map<String, List<int>> nativeScriptFiles = const {},
  });
}

/// 可选能力：读取完整的原生执行域文件，与被动离线素材分开提供。
/// 路径保留 native/ 前缀；返回不可变字节快照，不返回磁盘路径或执行脚本。
/// 角色不可用、没有脚本或文件集不完整时返回空映射。
abstract interface class CharacterNativeScriptRepository {
  Future<Map<String, Uint8List>> loadNativeScriptFiles(String characterId);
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

/// 可选能力：读取本机保存的原始角色卡文档（含 NyxCard 附带资源区），用于缺失附带正则的补收编。
abstract interface class CharacterSourceDocumentRepository {
  Future<Uint8List?> readCardSourceDocument(String characterId);
}

/// 可选能力：按点分路径读取公开角色文档的裁剪投影，支持磁盘旁路缓存以避免重复读取数 MB 整卡。
abstract interface class CharacterProjectedDocumentRepository {
  Future<Map<String, Object?>?> readCardDocumentProjection(
    String characterId,
    List<String> fields,
  );
}

typedef CharacterCardSummary = ({
  String id,
  String name,
  bool hasPortrait,
  int documentLength,
  int documentModifiedMicros,
});

/// 可选能力：列举可用角色卡片的轻量摘要（名称、头像状态与文档修订），避免冷启动时整卡解码。
abstract interface class CharacterSummaryRepository {
  Future<List<CharacterCardSummary>> listCardSummaries();
}

/// 可选能力：按本地 ID 读写完整的公开 V2/V3 角色文档，不创建新角色。
/// 文档沿用导出隐私投影，包含扩展、世界书和未知作者字段，不包含本机私有状态。
abstract interface class CharacterDocumentRepository {
  /// 缺失、已移除、非 V2/V3 或无法读取的角色返回 null。
  Future<Uint8List?> readCardDocument(String characterId);

  /// 返回卡片文档的字节长度与修改时间；调用方用它判断正文是否需要重新读取。
  /// 缺失、已移除或无法读取的角色返回 null。
  Future<({int length, int modifiedMicros})?> readCardDocumentStat(
    String characterId,
  );

  /// 独立读取静态 PNG 托管头像，不经过兼容素材预算，也不返回本机路径。
  /// 没有头像、角色不可用或头像校验失败时返回 null。
  Future<Uint8List?> readCardPortrait(String characterId);

  /// [expected] 必须是先前 [readCardDocument] 返回的完整公开文档。
  /// 在角色锁内比较公开投影，并保留本地 ID、变量身份及当前私有状态。
  /// [portrait] 为可选的静态 PNG 字节；[isCurrent] 在最终发布前核对。
  /// 公开文档冲突或租约失效时抛出 conflict，保存成功的 added 恒为 false。
  Future<SavedCharacter> replaceCardDocument(
    String characterId,
    Uint8List document, {
    required Uint8List expected,
    Uint8List? portrait,
    required bool Function() isCurrent,
  });
}

/// 单独读取经信封校验的原生声明，不向酒馆兼容消费者公开保留扩展。
abstract interface class CharacterNativeBlueprintRepository {
  Future<NyxCardNativeBlueprint?> loadNativeBlueprint(String characterId);
}

typedef SavedCharacter = ({CharacterCard card, bool added});

enum CharacterSaveIssue { invalidDraft, readOnly, conflict, unavailable }

final class CharacterSaveException implements PluginRpcError {
  const CharacterSaveException(this.issue);
  final CharacterSaveIssue issue;

  @override
  String get pluginRpcErrorCode => switch (issue) {
    CharacterSaveIssue.invalidDraft => 'invalid_arguments',
    CharacterSaveIssue.readOnly => 'unsupported',
    CharacterSaveIssue.conflict => 'resource_conflict',
    CharacterSaveIssue.unavailable => 'operation_failed',
  };
}
