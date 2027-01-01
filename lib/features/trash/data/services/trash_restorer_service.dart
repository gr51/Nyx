// 回收站恢复服务：解析各资源快照、解决同 ID 冲突并校验恢复结果。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/data/services/character_native_script_document.dart';
import 'package:nyx/features/library/data/services/native_character_resources.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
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
    this.memories,
  });

  final CharacterRepository characters;
  final ChatSessionRepository sessions;
  final ResourceCatalogRepository resources;
  final MemoryRepository? memories;

  Future<bool> restore(TrashItem item) async {
    if (item.isExpired()) return false;
    // 未知类别由枚举/回收站解码器拒绝；新增类别必须在此显式接线。
    switch (item.category) {
      case TrashItemCategory.session:
        var sessionDocument = item.payload;
        SessionMemory? sessionMemory;
        if (sessionDocument['format'] == 'nyx-session-trash') {
          final source = sessionDocument['session'];
          if (sessionDocument['version'] != 1 ||
              sessionDocument['sessionId'] != item.originalId ||
              source is! Map<String, Object?>) {
            return false;
          }
          final rawMemory = sessionDocument['sessionMemory'];
          if (rawMemory != null) {
            if (rawMemory is! Map<String, Object?>) return false;
            try {
              sessionMemory = MemoryMapper.decodeSession(
                Uint8List.fromList(utf8.encode(jsonEncode(rawMemory))),
                item.originalId,
              );
            } on FormatException {
              return false;
            }
          }
          sessionDocument = source;
        }
        final snapshot = ChatSessionMapper.decode(
          utf8.encode(jsonEncode(sessionDocument)),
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
          final ok =
              restored ||
              (await sessions.loadAll()).sessions.any(matchesSnapshot);
          if (ok && sessionMemory != null) {
            await _restoreSessionMemory(item.originalId, sessionMemory);
          }
          return ok;
        }
        final loaded = await sessions.loadAll();
        final existing = loaded.sessions
            .where((current) => current.id == item.originalId)
            .firstOrNull;
        if (existing != null) {
          final ok = matchesSnapshot(existing);
          if (ok && sessionMemory != null) {
            await _restoreSessionMemory(item.originalId, sessionMemory);
          }
          return ok;
        }
        // 无法排除同 ID 损坏记录时，不冒险覆盖现存文档。
        if (loaded.hasUnreadableRecords) return false;
        await sessions.save(snapshot);
        final ok = (await sessions.loadAll()).sessions.any(matchesSnapshot);
        if (ok && sessionMemory != null) {
          await _restoreSessionMemory(item.originalId, sessionMemory);
        }
        return ok;
      case TrashItemCategory.character:
        final imported = RegExp(r'^import-[0-9a-f]{64}$');
        final created = RegExp(r'^[0-9a-f]{32}$');
        final id = item.originalId;
        if (imported.stringMatch(id) != id && created.stringMatch(id) != id) {
          return false;
        }
        // 本地身份只取条目及版本化信封；卡片根 id 属于作者正文。
        // 旧条目直接保存卡片文档，继续按原始 originalId 恢复。
        var document = item.payload;
        if (document['format'] == 'nyx-character-trash') {
          final source = document['document'];
          if (document['version'] != 1 ||
              document['characterId'] != id ||
              source is! Map<String, Object?>) {
            return false;
          }
          document = source;
        }
        final envelope = item.payload;
        final bytes = Uint8List.fromList(utf8.encode(jsonEncode(document)));
        final Uint8List? portrait;
        final Map<String, Uint8List> offlineAssets;
        final Map<String, Uint8List> nativeScriptFiles;
        if (envelope['format'] == 'nyx-character-trash') {
          final portraitValue = envelope['portrait'];
          try {
            if (portraitValue != null && portraitValue is! String) {
              return false;
            }
            portrait = portraitValue == null
                ? null
                : base64Decode(portraitValue as String);
            final rawAssets = envelope['offlineAssets'];
            final decodedAssets = <String, Uint8List>{};
            if (rawAssets != null) {
              if (rawAssets is! Map<String, Object?>) return false;
              for (final entry in rawAssets.entries) {
                if (entry.value is! String) return false;
                decodedAssets[entry.key] = base64Decode(entry.value as String);
              }
            }
            offlineAssets = decodedAssets;
            nativeScriptFiles = CharacterNativeScriptDocument.decodeFiles(
              envelope['nativeScriptFiles'] ?? const <String, Object?>{},
              bytes,
            );
          } on NyxCardScriptLimitException {
            return false;
          } on FormatException {
            return false;
          }
        } else {
          portrait = null;
          offlineAssets = const {};
          nativeScriptFiles = const {};
          // 旧快照不含执行文件；不能把不完整原生脚本恢复为可用角色。
          if (CharacterNativeScriptDocument.blueprintOf(bytes) != null) {
            return false;
          }
        }
        final repository = characters;
        if (repository is RestorableCharacterRepository) {
          // 仓储在同一角色锁内核对完整源文档，成功返回即确认恢复。
          try {
            await (repository as RestorableCharacterRepository).restoreCard(
              id,
              bytes,
              portraitBytes: portrait,
              offlineAssets: offlineAssets,
              nativeScriptFiles: nativeScriptFiles,
            );
            await _restoreNativeCharacterResources(id, bytes);
            return true;
          } on CharacterSaveException catch (error) {
            if (error.issue == CharacterSaveIssue.conflict) return false;
            rethrow;
          }
        }
        final card = decodeCharacterDocument(bytes, id: id);
        if ((await characters.loadImported()).any((current) => current.id == id)) {
          return false;
        }
        // 重导会按快照字节派生新身份，也无法原子核对已有完整文档。
        if (imported.stringMatch(id) == id) return false;
        // saveCard 只保存可编辑投影，不能默默丢弃快照中的扩展或素材。
        if (!_sameJson(
          document,
          jsonDecode(utf8.decode(editCharacterDocument(card))),
        )) {
          return false;
        }
        // 兼容未实现可选恢复能力的仓储，仍保留旧有无损新建路径。
        final saved = await characters.saveCard(card);
        if (saved.added && _sameCharacter(saved.card, card)) {
          await _restoreNativeCharacterResources(id, bytes);
          return true;
        }
        return false;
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

  Future<void> _restoreNativeCharacterResources(
    String characterId,
    Uint8List sourceDocument,
  ) async {
    try {
      final decoded = await readNativeCharacterResources(
        sourceDocument,
        characterId,
      );
      if (decoded.resources.isEmpty) return;
      await appendMissingResourcesGuarded(
        resources,
        decoded.resources,
        checkCurrent: () {},
      );
    } on Object {
      // 非 NyxCard 文档或目录忙时不阻断角色恢复；已进回收站的世界书/正则也可在回收站单独恢复。
    }
  }

  Future<void> _restoreSessionMemory(
    String sessionId,
    SessionMemory memory,
  ) async {
    final repository = memories;
    if (repository == null) return;
    try {
      if (memory.entries.isNotEmpty) {
        await repository.saveEntries(sessionId, memory.entries);
      }
      if (memory.injectionSettings != null &&
          repository is SessionMemoryRepository) {
        await repository.saveSessionInjectionSettings(
          sessionId,
          memory.injectionSettings,
        );
      }
    } catch (_) {
      // 会话文档已恢复，长期记忆写回失败时不阻塞会话恢复主流程。
    }
  }

  static bool _sameCharacter(CharacterCard a, CharacterCard b) =>
      a.id == b.id &&
      sameEditableCharacter(a, b) &&
      a.hasLorebook == b.hasLorebook &&
      a.hasEmbeddedScripts == b.hasEmbeddedScripts &&
      a.runtimeProtocolId == b.runtimeProtocolId;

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
