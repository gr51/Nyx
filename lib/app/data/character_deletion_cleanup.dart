// 角色移除后的跨模块关联清理：同步回收会话、记忆、向量索引、插件状态及未被引用的角色专属世界书与正则。
import 'dart:developer' as developer;
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/core/storage/drift_database_driver.dart';
import 'package:nyx/core/storage/sqlite_document_schema.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/chat_resources/domain/services/character_worldbook.dart';
import 'package:nyx/features/image_generation/data/repositories/local_session_visual_repository.dart';
import 'package:nyx/features/image_generation/domain/models/session_visual_cast.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/stories/data/repositories/sqlite_session_operation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';

final class CharacterDeletionCleanupCoordinator {
  const CharacterDeletionCleanupCoordinator({
    required this.sessions,
    required this.resources,
    required this.memories,
    required this.pluginStates,
    this.isCharacterRemoved,
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final ChatSessionRepository sessions;
  final ResourceCatalogRepository resources;
  final MemoryRepository memories;
  final PluginSessionStateRepository pluginStates;

  /// 在执行关联资源删除前复核目标角色仍处于已移除状态，防止并发恢复或重导后误删。
  final Future<bool> Function(String characterId)? isCharacterRemoved;
  final Future<Directory> Function() documentsDirectory;

  Future<bool> _stillRemoved(String characterId) async {
    final check = isCharacterRemoved;
    if (check == null) return true;
    try {
      return await check(characterId);
    } on Object {
      return false;
    }
  }

  Future<void> cleanAfterCharacterDeleted(String characterId) async {
    final remainingSessions = <ChatSessionSnapshot>[];
    var sessionsVerified = false;
    try {
      if (!await _stillRemoved(characterId)) return;
      final loaded = await sessions.loadAll();
      final matching = <ChatSession>[];
      for (final snapshot in loaded.sessions) {
        if (snapshot.character.id == characterId) {
          matching.add(ChatSession.fromSnapshot(snapshot));
        } else {
          remainingSessions.add(snapshot);
        }
      }
      if (!await _stillRemoved(characterId)) return;
      final sessionDeletion = sessions is ChatSessionDeletion
          ? sessions as ChatSessionDeletion
          : null;
      final sessionMemoryDeletion = memories is SessionMemoryDeletion
          ? memories as SessionMemoryDeletion
          : null;
      final characterMemory = memories is CharacterMemoryRepository
          ? memories as CharacterMemoryRepository
          : null;
      final localPluginStates = pluginStates is LocalPluginSessionStateRepository
          ? pluginStates as LocalPluginSessionStateRepository
          : null;
      final deletedSessionIds = <String>{};
      final deletedSessions = <ChatSession>[];
      for (final session in matching) {
        if (sessionDeletion != null) {
          try {
            await sessionDeletion.delete(
              session.snapshot(),
              savedRevision: session.savedRevision,
            );
            deletedSessionIds.add(session.id);
            deletedSessions.add(session);
          } catch (error, stackTrace) {
            // 未成功删除的会话仍在磁盘上，纳入剩余会话集合以保护其引用的世界书与正则。
            remainingSessions.add(session.snapshot());
            developer.log(
              '角色关联会话删除失败',
              name: 'Nyx.library',
              level: 1000,
              error: error,
              stackTrace: stackTrace,
            );
          }
        } else {
          remainingSessions.add(session.snapshot());
        }
      }
      await Future.wait<void>([
        for (final session in deletedSessions)
          if (sessionMemoryDeletion != null)
            sessionMemoryDeletion.deleteSessionMemory(session.id),
        if (characterMemory != null)
          characterMemory.deleteCharacterMemory(characterId),
        if (localPluginStates != null && deletedSessionIds.isNotEmpty)
          localPluginStates.deleteForSessions(deletedSessionIds),
      ]);
      await _cleanMemoryVectors(characterId, deletedSessions);
      await _cleanSessionVisuals(deletedSessionIds);
      await _cleanSessionOperations(deletedSessionIds);
      // 存在无法读取的会话文件时，无法证明无其他会话引用世界书/正则，保守保留资源。
      sessionsVerified = !loaded.hasUnreadableRecords;
    } catch (error, stackTrace) {
      developer.log(
        '角色关联会话、记忆及插件状态清理失败',
        name: 'Nyx.library',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
    }

    await _cleanCharacterResources(
      characterId,
      remainingSessions,
      allowResourceDeletion: sessionsVerified,
    );
  }

  Future<void> _cleanMemoryVectors(
    String characterId,
    List<ChatSession> matching,
  ) async {
    final root = await documentsDirectory();
    final vectorFile = File.fromUri(
      root.uri.resolve(SqliteMemoryVectorRepository.defaultFileName),
    );
    if (!await vectorFile.exists()) return;
    final vectors = SqliteMemoryVectorRepository(
      documentsDirectory: documentsDirectory,
    );
    try {
      for (final session in matching) {
        await vectors.deleteSession(session.id);
      }
      await vectors.deleteBySourcePrefix(
        MemoryVectorIndexer.characterSummaryPrefix(characterId),
      );
    } catch (_) {
      // 向量索引库不可用或无原生 SQLite 运行时，不阻塞删卡清理。
    } finally {
      await vectors.close();
    }
  }

  Future<void> _cleanSessionVisuals(Set<String> sessionIds) async {
    if (sessionIds.isEmpty) return;
    final visuals = LocalSessionVisualRepository(
      documentsDirectory: documentsDirectory,
    );
    final candidatePaths = <String>{};
    for (final sessionId in sessionIds) {
      try {
        final state = await visuals.load(sessionId);
        candidatePaths.addAll(_visualAssetPaths(state));
        await visuals.deleteSession(sessionId);
      } catch (_) {}
    }
    for (final path in candidatePaths) {
      try {
        await visuals.deleteImageIfUnreferenced(path, inUse: () => false);
      } catch (_) {}
    }
  }

  Set<String> _visualAssetPaths(SessionVisualState state) => {
    for (final member in state.members) ...member.referenceImagePaths,
    for (final image in state.gallery) image.imagePath,
    for (final candidate in state.candidates)
      if (candidate.status != ImageCandidateStatus.discarded)
        candidate.imagePath,
    ?state.stageBackgroundPath,
    ?state.stageSpritePath,
  };

  Future<void> _cleanSessionOperations(Set<String> sessionIds) async {
    if (sessionIds.isEmpty) return;
    final root = await documentsDirectory();
    final dbFile = File.fromUri(root.uri.resolve(sqliteDocumentFileName));
    if (!await dbFile.exists()) return;
    final driver = DriftDatabaseDriver(
      documentsDirectory: documentsDirectory,
    );
    final store = driver.openDocumentStore();
    final operations = SqliteSessionOperationRepository(store: store);
    try {
      for (final sessionId in sessionIds) {
        await operations.deleteSession(sessionId);
      }
    } catch (_) {
    } finally {
      await operations.dispose();
      await store.close();
    }
  }

  Future<void> _cleanCharacterResources(
    String characterId,
    List<ChatSessionSnapshot> remainingSessions, {
    required bool allowResourceDeletion,
  }) async {
    try {
      final referencedWorldbooks = <String>{
        for (final session in remainingSessions) ...[
          ?session.resources.characterWorldbookId,
          ...session.resources.worldbookIds,
        ],
      };
      final referencedRegexIds = <String>{
        for (final session in remainingSessions)
          ...session.resources.regexRuleIds,
      };
      final ownWorldbookId = characterWorldbookId(characterId);

      for (var attempt = 0; attempt < 3; attempt++) {
        if (!await _stillRemoved(characterId)) return;
        try {
          var catalog = await resources.load();
          if (allowResourceDeletion) {
            final sharedWorldbooks = <String>{
              ...referencedWorldbooks,
              ...catalog.defaultWorldbookIds,
              for (final entry in catalog.characterWorldbookBindings.entries)
                if (entry.key != characterId) ...[
                  ?entry.value.primaryId,
                  ...entry.value.additionalIds,
                ],
            };

            if (ownWorldbookId != null &&
                !sharedWorldbooks.contains(ownWorldbookId)) {
              final ownBook = catalog.worldbooks
                  .where((book) => book.id == ownWorldbookId)
                  .firstOrNull;
              if (ownBook != null) {
                if (!await _stillRemoved(characterId)) return;
                catalog = await _deleteWithCatalogCas(
                  ownBook,
                  expectedRevision: catalog.revision,
                );
              }
            }

            final ownRegexIds = [
              for (final rule in catalog.regexRules)
                if (characterRegexRuleIndex(characterId, rule.id) != null &&
                    !referencedRegexIds.contains(rule.id))
                  rule.id,
            ];
            for (final ruleId in ownRegexIds) {
              final currentRule = catalog.regexRules
                  .where((item) => item.id == ruleId)
                  .firstOrNull;
              if (currentRule != null) {
                if (!await _stillRemoved(characterId)) return;
                catalog = await _deleteWithCatalogCas(
                  currentRule,
                  expectedRevision: catalog.revision,
                );
              }
            }
          }

          if (catalog.characterWorldbookBindings.containsKey(characterId)) {
            if (!await _stillRemoved(characterId)) return;
            try {
              await resources.clearCharacterWorldbooks(
                characterId,
                expectedRevision: catalog.revision,
              );
            } on ResourceCatalogException catch (error) {
              if (error.issue != ResourceCatalogIssue.unsupported) rethrow;
            }
          }
          return;
        } on ResourceCatalogException catch (error) {
          if (error.issue != ResourceCatalogIssue.conflict || attempt == 2) {
            rethrow;
          }
        }
      }
    } catch (error, stackTrace) {
      developer.log(
        '角色关联世界书及正则清理失败',
        name: 'Nyx.library',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ResourceCatalogSnapshot> _deleteWithCatalogCas(
    CatalogResource resource, {
    required int expectedRevision,
  }) async {
    try {
      return await resources.deleteGuarded(
        resource,
        expectedRevision: expectedRevision,
        checkCurrent: () {},
      );
    } on ResourceCatalogException catch (error) {
      if (error.issue == ResourceCatalogIssue.unsupported) {
        return resources.delete(resource);
      }
      rethrow;
    }
  }
}
