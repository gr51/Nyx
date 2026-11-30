// 组合应用共享仓库与备份协调器，区分应用持有的服务和外部注入实例。
import 'package:nyx/features/backup/data/repositories/local_backup_repository.dart';
import 'package:nyx/features/backup/data/services/backup_write_barrier.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/presentation/services/backup_lifecycle_coordinator.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_export_repository.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_regex_matcher.dart';
import 'package:nyx/features/chat_resources/data/services/local_resource_backup_service.dart';
import 'package:nyx/features/chat_resources/data/services/nyx_default_resources.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_backup_service.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/memory/data/repositories/local_memory_repository.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/storage_stats/data/repositories/local_storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_history_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/usage_stats/data/repositories/local_usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

/// 应用级装配入口：视图拿到具体依赖，不必知道它们由构造器还是 DI 容器提供。
final class AppDependencies {
  factory AppDependencies({
    required Future<void> Function() reloadApplication,
    CharacterRepository? characters,
    ChatSessionRepository? sessions,
    ChatHistoryRepository? history,
    ResourceCatalogRepository? resources,
    ResourceExportRepository? resourceExports,
    ResourceBackupService? resourceBackup,
    RegexMatcher? regex,
    PluginPackageRepository? plugins,
    PluginSessionStateRepository? pluginStates,
    BackupRepository? backup,
    MemoryRepository? memory,
    TrashRepository? trash,
    StorageStatsRepository? storageStats,
    UsageStatsRepository? usageStats,
  }) {
    final trashRepository = trash ?? LocalTrashRepository();
    final catalog =
        resources ??
        LocalResourceCatalogRepository(trashRepository: trashRepository);
    final ownedRegex = regex == null ? IsolateRegexMatcher() : null;
    final ownedPlugins = plugins == null
        ? LocalPluginPackageRepository()
        : null;
    return AppDependencies._(
      reloadApplication: reloadApplication,
      backup: backup ?? LocalBackupRepository(),
      characters:
          characters ??
          LocalCharacterRepository(trashRepository: trashRepository),
      sessions:
          sessions ??
          LocalChatSessionRepository(trashRepository: trashRepository),
      resources: catalog,
      resourceBackup: resourceBackup ?? LocalResourceBackupService(catalog),
      regex: regex ?? ownedRegex!,
      plugins: plugins ?? ownedPlugins!,
      history: history ?? LocalChatHistoryRepository(),
      resourceExports: resourceExports ?? LocalResourceExportRepository(),
      pluginStates: pluginStates ?? LocalPluginSessionStateRepository(),
      memory: memory ?? const LocalMemoryRepository(),
      trash: trashRepository,
      storageStats: storageStats ?? LocalStorageStatsRepository(),
      usageStats: usageStats ?? LocalUsageStatsRepository(),
      ownedRegex: ownedRegex,
      ownedPlugins: ownedPlugins,
      seedDefaults: resources == null,
    );
  }

  AppDependencies._({
    required Future<void> Function() reloadApplication,
    required BackupRepository backup,
    required this.characters,
    required this.sessions,
    required this.resources,
    required this.resourceBackup,
    required this.regex,
    required this.plugins,
    required this.history,
    required this.resourceExports,
    required this.pluginStates,
    required this.memory,
    required this.trash,
    required this.storageStats,
    required this.usageStats,
    required IsolateRegexMatcher? ownedRegex,
    required LocalPluginPackageRepository? ownedPlugins,
    required bool seedDefaults,
  }) : _ownedRegex = ownedRegex,
       _ownedPlugins = ownedPlugins,
       _seedDefaults = seedDefaults {
    backupLifecycle = BackupLifecycleCoordinator(
      reloadApplication: reloadApplication,
      drainStorage: _drainBackupStorage,
    );
    backupViewModel = BackupViewModel(
      repository: backup,
      quiesce: backupLifecycle.quiesce,
      onResume: backupLifecycle.recoverPause,
      onRestored: backupLifecycle.reloadAfterRestore,
    );
  }

  final CharacterRepository characters;
  final ChatSessionRepository sessions;
  final ResourceCatalogRepository resources;
  final ResourceBackupService resourceBackup;
  final RegexMatcher regex;
  final PluginPackageRepository plugins;
  late final BackupLifecycleCoordinator backupLifecycle;
  late final BackupViewModel backupViewModel;
  final ChatHistoryRepository history;
  final ResourceExportRepository resourceExports;
  final PluginSessionStateRepository pluginStates;
  final MemoryRepository memory;
  final TrashRepository trash;
  final StorageStatsRepository storageStats;
  final UsageStatsRepository usageStats;
  final IsolateRegexMatcher? _ownedRegex;
  final LocalPluginPackageRepository? _ownedPlugins;
  final bool _seedDefaults;
  Future<void>? _initialResourceSeed;

  void seedInitialResources() {
    if (!_seedDefaults) return;
    _initialResourceSeed ??= NyxDefaultResources.seedIfEmpty(
      resources.load,
      resources.append,
      resources.setDefaultPreset,
    ).then<void>((_) {}, onError: (Object _, StackTrace _) {});
  }

  Future<void> _drainBackupStorage() async {
    await _initialResourceSeed;
    await BackupWriteBarrier.drain();
  }

  void invalidateAfterRestore() {
    LocalResourceCatalogRepository.invalidateAfterRestore();
    LocalCharacterRepository.invalidateAfterRestore();
    _ownedPlugins?.invalidatePending();
  }

  void dispose() {
    backupViewModel.dispose();
    _ownedRegex?.close();
  }
}
