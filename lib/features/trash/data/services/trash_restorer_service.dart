// 回收站恢复服务：解析各资源快照、解决同 ID 冲突并校验恢复结果。
import 'dart:convert';

import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';

/// 负责将回收站项目恢复至原始仓储。
/// 处理 JSON 快照校验、现有数据冲突解决及恢复后一致性验证。
final class TrashRestorerService {
  const TrashRestorerService({
    required this.characters,
    required this.sessions,
    required this.resources,
  });

  final CharacterRepository characters;
  final ChatSessionRepository sessions;
  final ResourceCatalogRepository resources;

  Future<bool> restore(TrashItem item) async {
    if (item.isExpired()) return false;
    // 未知类别由枚举/回收站解码器拒绝；新增类别必须在此显式接线。
    switch (item.category) {
      case TrashItemCategory.session:
        final snapshot = ChatSessionMapper.decode(
          utf8.encode(jsonEncode(item.payload)),
          fileId: item.originalId,
        );
        bool matchesSnapshot(ChatSessionSnapshot current) =>
            current.id == item.originalId &&
            _sameJson(
              ChatSessionMapper.encode(current),
              ChatSessionMapper.encode(snapshot),
            );
        final repository = sessions;
        if (repository is ChatSessionRestore) {
          // 目标检查与写入在会话仓储内串行，已有目标只能做幂等校验。
          final restored = await (repository as ChatSessionRestore)
              .restoreIfAbsent(snapshot);
          return restored ||
              (await sessions.loadAll()).sessions.any(matchesSnapshot);
        }
        final loaded = await sessions.loadAll();
        final existing = loaded.sessions
            .where((current) => current.id == item.originalId)
            .firstOrNull;
        if (existing != null) return matchesSnapshot(existing);
        // 无法排除同 ID 损坏记录时，不冒险覆盖现存文档。
        if (loaded.hasUnreadableRecords) return false;
        await sessions.save(snapshot);
        return (await sessions.loadAll()).sessions.any(matchesSnapshot);
      case TrashItemCategory.character:
        final imported = RegExp(r'^import-[0-9a-f]{64}$');
        final created = RegExp(r'^[0-9a-f]{32}$');
        final id = item.originalId;
        if (imported.stringMatch(id) != id && created.stringMatch(id) != id) {
          return false;
        }
        if (item.payload.containsKey('id') && item.payload['id'] != id) {
          return false;
        }
        final bytes = utf8.encode(jsonEncode(item.payload));
        final card = decodeCharacterDocument(bytes, id: id);
        final repository = characters;
        if (created.stringMatch(id) == id &&
            repository is RestorableCharacterRepository) {
          // 仓储在角色锁内校验完整快照并重新激活，避免检查后并发覆盖。
          final saved = await (repository as RestorableCharacterRepository)
              .restoreCard(id, bytes);
          return _sameCharacter(saved.card, card);
        }
        for (final current in await characters.loadImported()) {
          if (current.id == id) return _sameCharacter(current, card);
        }
        final SavedCharacter saved;
        if (imported.stringMatch(id) == id) {
          // 保留原始扩展；重导接口也负责重新激活软删除的导入卡。
          final draft = decodeCharacterFile(bytes);
          saved = await characters.saveImport(CharacterImportDraft(
            card: card,
            sourceDocument: bytes,
            portraitBytes: draft.portraitBytes,
          ));
        } else {
          // saveCard 只保存可编辑投影，不能默默丢弃快照中的扩展或素材。
          if (!_sameJson(
            item.payload,
            jsonDecode(utf8.decode(editCharacterDocument(card))),
          )) {
            return false;
          }
          // 兼容未实现可选恢复能力的仓储，仍保留旧有无损新建路径。
          saved = await characters.saveCard(card);
        }
        return _sameCharacter(saved.card, card);
      case TrashItemCategory.worldbook:
      case TrashItemCategory.regex:
      case TrashItemCategory.preset:
        final resource = switch (item.category) {
          TrashItemCategory.worldbook => WorldbookMapper.decode(item.payload),
          TrashItemCategory.regex => RegexRuleMapper.decode(item.payload),
          TrashItemCategory.preset => PresetMapper.decode(item.payload),
          _ => throw const FormatException('Unsupported trash category'),
        };
        ResourceCatalogMapper.validateResource(resource);
        if (resource.id != item.originalId) return false;
        final catalog = await resources.load();
        for (final kind in ResourceKind.values) {
          for (final current in catalog.resources(kind)) {
            if (current.id == item.originalId) {
              return _sameResource(current, resource);
            }
          }
        }
        // create 保留 ID 并分配新修订；并发同 ID 写入由仓储拒绝。
        final saved = await resources.create(resource.withRevision(0));
        return saved.resources(resource.kind).any(
          (current) => current.id == item.originalId &&
              _sameResource(current, resource),
        );
    }
  }

  static bool _sameCharacter(CharacterCard a, CharacterCard b) =>
      a.id == b.id &&
      sameEditableCharacter(a, b) &&
      a.hasLorebook == b.hasLorebook &&
      a.hasEmbeddedScripts == b.hasEmbeddedScripts &&
      a.runtimeProtocol == b.runtimeProtocol;

  static bool _sameResource(CatalogResource a, CatalogResource b) =>
      a.kind == b.kind && _sameJson(_resourceJson(a), _resourceJson(b));

  static Object _resourceJson(CatalogResource resource) => switch (resource) {
        Preset() => PresetMapper.encode(resource.withRevision(0)),
        Worldbook() => WorldbookMapper.encode(resource.withRevision(0)),
        RegexRule() => RegexRuleMapper.encode(resource.withRevision(0)),
        QuickPhrase() => throw const FormatException('Unsupported trash resource'),
      };

  static bool _sameJson(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every(
        (key) => b.containsKey(key) && _sameJson(a[key], b[key]),
      );
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          a.indexed.every((entry) => _sameJson(entry.$2, b[entry.$1]));
    }
    return a == b;
  }
}
