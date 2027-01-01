// 集中装配持久化分区，备份复用参与者，磁盘统计直接复用其声明的存储区域。
import 'dart:io';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:nyx/core/storage/backup_failure.dart';
import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_document_schema.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/appearance/data/services/appearance_backup_participant.dart';
import 'package:nyx/features/appearance/data/services/custom_style_backup_participant.dart';
import 'package:nyx/features/chat_resources/data/services/resource_backup_participant.dart';
import 'package:nyx/features/library/data/repositories/test_character_catalog.dart';
import 'package:nyx/features/library/data/services/character_backup_participant.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/data/services/memory_backup_participant.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/personas/data/services/persona_backup_participant.dart';
import 'package:nyx/features/plugins/data/services/plugin_backup_participant.dart';
import 'package:nyx/features/rules/data/services/rule_backup_participant.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/stories/data/services/card_storage_backup_participant.dart';
import 'package:nyx/features/stories/data/services/chat_bookmark_mapper.dart';
import 'package:nyx/features/stories/data/services/global_variable_backup_participant.dart';
import 'package:nyx/features/stories/data/services/session_backup_participant.dart';
import 'package:nyx/features/tables/data/services/table_backup_participant.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/usage_stats/data/repositories/local_usage_stats_repository.dart';

final class StorageAreaRegistration {
  const StorageAreaRegistration({required this.category, required this.area});

  final StorageCategory category;
  final BackupStorageArea area;
}

final class AppStorageRegistry {
  AppStorageRegistry._(this.backupParticipants, this.storageAreas);

  final List<BackupSectionParticipant> backupParticipants;
  final List<StorageAreaRegistration> storageAreas;

  /// Backup supplies both validated roots and an optional SQLite connection;
  /// usage scanning can omit a missing root and never opens a database.
  /// Secure model configuration remains with its secure store on the caller.
  static Future<AppStorageRegistry> create({
    required Directory? documents,
    required Directory? support,
    SqliteNamespaceStore? sqlite,
    Directory? restoreStage,
    Directory? restoreRollback,
    void Function()? visitDocumentEntry,
  }) async {
    final participants = <BackupSectionParticipant>[];
    final areas = <StorageAreaRegistration>[];

    void registerAreas(
      Iterable<BackupStorageArea> storage,
      StorageCategory category,
    ) {
      areas.addAll([
        for (final area in storage)
          StorageAreaRegistration(category: category, area: area),
      ]);
    }

    void register(FileBackupParticipant participant, StorageCategory category) {
      participants.add(participant);
      registerAreas(participant.areas, category);
    }

    void statisticsOnly(
      Directory root,
      String name,
      StorageCategory category, {
      bool isDirectory = false,
    }) {
      final path = '${root.path}/$name';
      registerAreas([
        BackupStorageArea(
          archivePath: name,
          target: isDirectory ? Directory(path) : File(path),
          isDirectory: isDirectory,
        ),
      ], category);
    }

    if (documents != null) {
      final bookmarks = <String>[];
      final memory = <String>[];
      if (restoreRollback == null) {
        var visited = 0;
        await for (final entry in documents.list(followLinks: false)) {
          if (visitDocumentEntry != null) {
            visitDocumentEntry();
          } else if (++visited > 60000) {
            throw const BackupFailure(BackupFailureKind.limitExceeded);
          }
          if (entry is! File) continue;
          final name = entry.uri.pathSegments.last;
          if (ChatBookmarkMapper.sessionIdFromFileName(name) != null) {
            bookmarks.add(name);
          } else if (MemoryMapper.isMemorySidecarFileName(name)) {
            memory.add(name);
          }
        }
      }

      // 发布前合并旧、新侧车；重放时以已落盘计划重建顺序，不能再依赖已换入的目录。
      Future<List<String>?> plannedAreas(BackupSection section) async {
        final root = restoreRollback;
        if (root == null) return null;
        return FileBackupParticipant.recoveryAreaNames(
          Directory('${root.path}/${section.name}'),
        );
      }

      final sessionPlan = await plannedAreas(BackupSection.sessions);
      final memoryPlan = await plannedAreas(BackupSection.memory);
      if (sessionPlan != null) {
        bookmarks
          ..clear()
          ..addAll(sessionPlan.where(
            (name) => ChatBookmarkMapper.sessionIdFromFileName(name) != null,
          ));
      } else if (restoreStage != null && restoreRollback == null) {
        final stage = Directory('${restoreStage.path}/sections/sessions');
        if (await FileSystemEntity.type(stage.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          bookmarks.addAll(await SessionBackupParticipant.listBookmarks(stage));
        }
      }
      if (memoryPlan != null) {
        memory
          ..clear()
          ..addAll(memoryPlan.where(MemoryMapper.isMemorySidecarFileName));
      } else if (restoreStage != null && restoreRollback == null) {
        final stage = Directory('${restoreStage.path}/sections/memory');
        if (await FileSystemEntity.type(stage.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          memory.addAll(await MemoryBackupParticipant.listSessions(stage));
        }
      }
      final bookmarkAreas = bookmarks.toSet().toList()..sort();
      final memoryAreas = memory.toSet().toList()..sort();

      register(
        CharacterBackupParticipant(documents),
        StorageCategory.charactersAndAvatars,
      );
      register(
        PersonaBackupParticipant(documents),
        StorageCategory.charactersAndAvatars,
      );
      register(
        SessionBackupParticipant(documents, bookmarkNames: bookmarkAreas),
        StorageCategory.sessions,
      );
      register(
        ResourceBackupParticipant(documents),
        StorageCategory.resourceCatalog,
      );
      register(
        MemoryBackupParticipant(documents, sessionNames: memoryAreas),
        StorageCategory.sessions,
      );
      register(GlobalVariableBackupParticipant(documents), StorageCategory.sessions);

      // 回收站、用量账本、本地引导和卡片授权沿用设备本地状态语义。
      // 测试角色是外部提供的只读调试输入，也不随用户备份恢复。
      statisticsOnly(documents, LocalTrashRepository.documentFileName, StorageCategory.trash);
      statisticsOnly(documents, LocalUsageStatsRepository.documentFileName, StorageCategory.applicationState);
      statisticsOnly(documents, appStateDirectoryName, StorageCategory.applicationState, isDirectory: true);
      statisticsOnly(documents, TestCharacterCatalog.directoryName, StorageCategory.charactersAndAvatars, isDirectory: true);

      // SQLite 以命名空间导出；空间统计只计共享主文件和实际存在的侧车。
      const db = sqliteDocumentFileName;
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        statisticsOnly(documents, '$db$suffix', StorageCategory.database);
      }
      const vectorDb = SqliteMemoryVectorRepository.defaultFileName;
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        statisticsOnly(documents, '$vectorDb$suffix', StorageCategory.database);
      }
    }
    if (support != null) {
      register(
        CustomStyleBackupParticipant(support),
        StorageCategory.appearanceBackgrounds,
      );
    }
    if (documents != null && support != null) {
      register(
        AppearanceBackupParticipant(documents, support),
        StorageCategory.appearanceBackgrounds,
      );
      register(PluginBackupParticipant(documents, support), StorageCategory.plugins);
    } else {
      registerAreas(
        AppearanceBackupParticipant.areasFor(documents, support),
        StorageCategory.appearanceBackgrounds,
      );
      registerAreas(
        PluginBackupParticipant.areasFor(documents, support),
        StorageCategory.plugins,
      );
    }

    if (sqlite != null) {
      participants.addAll([
        TableBackupParticipant(sqlite),
        RuleBackupParticipant(sqlite),
        CardStorageBackupParticipant(sqlite),
      ]);
    }
    return AppStorageRegistry._(
      List.unmodifiable(participants),
      List.unmodifiable(areas),
    );
  }
}
