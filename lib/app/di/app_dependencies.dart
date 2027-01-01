// 组合应用共享仓库与备份协调器，区分应用持有的服务和外部注入实例。
import 'dart:async';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/backup/data/repositories/local_backup_repository.dart';
import 'package:nyx/features/backup/data/services/backup_write_barrier.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/domain/services/backup_lifecycle_coordinator.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';
import 'package:nyx/features/stories/data/services/generation_connection_tester.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_tester.dart';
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
import 'package:nyx/features/library/data/services/nyx_default_characters.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/memory/data/repositories/local_memory_repository.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/storage_stats/data/repositories/local_storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_history_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';

import '../data/character_deletion_cleanup.dart';
import '../data/usage_stats_lifecycle_adapter.dart';

import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/usage_stats/data/repositories/local_usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

import 'app_bundled_plugins.dart';

/// 一代恢复敏感仓库及其自有连接；换代时整体退役和关闭。
final class AppRepositoryGeneration {
  AppRepositoryGeneration({
    required this.characters,
    required this.sessions,
    required this.resources,
    required this.resourceBackup,
    required this.regex,
    required this.storageStats,
    required this.history,
    required this.resourceExports,
    required this.plugins,
    required this.pluginStates,
    required this.memory,
    required this.trash,
    required this.usageStats,
    required this._ownedTrash,
    required LocalUsageStatsRepository? ownedUsageStats,
    required this.generation,
    required this.seedDefaults,
    required this.seedCharacters,
  }) : _ownedUsageStats = ownedUsageStats,
       usageStatsLifecycle = switch (usageStats) {
         final UsageStatsLifecycle lifecycle => lifecycle,
         _ => ownedUsageStats,
       };

  final CharacterRepository characters;
  final ChatSessionRepository sessions;
  final ResourceCatalogRepository resources;
  final ResourceBackupService resourceBackup;
  final RegexMatcher regex;
  final StorageStatsRepository storageStats;
  final ChatHistoryRepository history;
  final ResourceExportRepository resourceExports;
  final PluginInstallationRepository plugins;
  final PluginSessionStateRepository pluginStates;
  final MemoryRepository memory;
  final TrashRepository trash;
  final UsageStatsRepository usageStats;
  LocalTrashRepository? get trashLifecycle => trash is LocalTrashRepository
      ? trash as LocalTrashRepository
      : _ownedTrash;
  final UsageStatsLifecycle? usageStatsLifecycle;
  final UsageStatsGenerationProducer generation;
  final LocalTrashRepository? _ownedTrash;
  final LocalUsageStatsRepository? _ownedUsageStats;
  final bool seedDefaults;
  final bool seedCharacters;
  bool _retired = false;
  Future<void>? _closing;

  BackupWriterLifecycleOwner? get trashOwner =>
      trash is BackupWriterLifecycleOwner
      ? trash as BackupWriterLifecycleOwner
      : null;
  BackupWriterLifecycleOwner? get usageStatsOwner =>
      usageStats is BackupWriterLifecycleOwner
      ? usageStats as BackupWriterLifecycleOwner
      : null;

  Future<void> initialize() async {
    await trashLifecycle?.initialize();
    await usageStatsLifecycle?.initialize();
  }

  void retireAfterRestore() {
    if (_retired) return;
    _retired = true;
    generation.retireAfterRestore();
    trashOwner?.retireAfterRestore();
    usageStatsOwner?.retireAfterRestore();
  }

  Future<void> close() {
    final active = _closing;
    if (active != null) return active;
    final completion = Completer<void>();
    _closing = completion.future;
    Future<void>.sync(() async {
      Object? firstError;
      StackTrace? firstStack;
      try {
        await generation.drainForBackup();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
      for (final owner in [
        trashOwner,
        usageStatsOwner,
      ].whereType<BackupWriterLifecycleOwner>()) {
        try {
          await owner.drainForBackup();
        } catch (error, stack) {
          firstError ??= error;
          firstStack ??= stack;
        }
      }
      try {
        await _ownedTrash?.close();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
      try {
        await _ownedUsageStats?.close();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStack!);
      }
    }).then<void>(
      (_) {
        completion.complete();
      },
      onError: (Object error, StackTrace stack) {
        _closing = null;
        completion.completeError(error, stack);
      },
    );
    return completion.future;
  }
}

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
    PluginInstallationRepository? plugins,
    PluginSessionStateRepository? pluginStates,
    BackupRepository? backup,
    MemoryRepository? memory,
    TrashRepository? trash,
    StorageStatsRepository? storageStats,
    UsageStatsRepository? usageStats,
    ChatGenerationRepository? generation,
    ChatWorldbookTokenizerProvider tokenizerProvider =
        const UnsupportedChatWorldbookTokenizerProvider(),
  }) {
    final ownedRegex = regex == null ? IsolateRegexMatcher() : null;
    final ownedPlugins =
        plugins ??
        LocalPluginPackageRepository(
          bundledCatalog: appBundledPlugins,
          legacyBundledIds: {
            for (final entry in appBundledPlugins.entries) entry.id,
          },
        );
    AppRepositoryGeneration createRepositories({bool replacement = false}) {
      if (replacement &&
          (generation != null ||
              trash is BackupWriterLifecycleOwner ||
              usageStats is BackupWriterLifecycleOwner ||
              usageStats is UsageStatsLifecycle)) {
        throw StateError(
          'Injected lifecycle repositories cannot be reused after restore',
        );
      }
      final ownedTrash = trash == null ? LocalTrashRepository() : null;
      final trashRepository = trash ?? ownedTrash!;
      final catalog =
          resources ??
          LocalResourceCatalogRepository(trashRepository: trashRepository);
      final pluginStateRepository =
          pluginStates ?? LocalPluginSessionStateRepository();
      final memoryRepository = memory ?? const LocalMemoryRepository();
      final sessionRepository =
          sessions ??
          LocalChatSessionRepository(
            trashRepository: trashRepository,
            memoryRepository: memoryRepository,
          );
      late final CharacterRepository characterRepository;
      final deletionCleanup = CharacterDeletionCleanupCoordinator(
        sessions: sessionRepository,
        resources: catalog,
        memories: memoryRepository,
        pluginStates: pluginStateRepository,
        isCharacterRemoved: (characterId) async =>
            !await characterRepository.withAvailableImported(
              characterId,
              (_) {},
            ),
      );
      characterRepository =
          characters ??
          LocalCharacterRepository(
            trashRepository: trashRepository,
            onCharacterDeleted: deletionCleanup.cleanAfterCharacterDeleted,
          );
      final ownedUsageStats = usageStats == null
          ? LocalUsageStatsRepository()
          : null;
      final usageRepository = usageStats ?? ownedUsageStats!;
      return AppRepositoryGeneration(
        characters: characterRepository,
        sessions: sessionRepository,
        resources: catalog,
        resourceBackup: resourceBackup ?? LocalResourceBackupService(catalog),
        regex: regex ?? ownedRegex!,
        storageStats: storageStats ?? LocalStorageStatsRepository(),
        history: history ?? LocalChatHistoryRepository(),
        resourceExports: resourceExports ?? LocalResourceExportRepository(),
        plugins: ownedPlugins,
        pluginStates: pluginStateRepository,
        memory: memoryRepository,
        trash: trashRepository,
        usageStats: usageRepository,
        ownedTrash: ownedTrash,
        ownedUsageStats: ownedUsageStats,
        generation: UsageStatsGenerationProducer(
          replacement
              ? HttpChatGenerationRepository(
                  usageStatsRepository: usageRepository,
                  headerTimeout: const Duration(seconds: 30),
                  startTimeout: const Duration(seconds: 90),
                  idleTimeout: const Duration(seconds: 45),
                  totalTimeout: const Duration(minutes: 5),
                )
              : generation ??
                    HttpChatGenerationRepository(
                      usageStatsRepository: usageRepository,
                      headerTimeout: const Duration(seconds: 30),
                      startTimeout: const Duration(seconds: 90),
                      idleTimeout: const Duration(seconds: 45),
                      totalTimeout: const Duration(minutes: 5),
                    ),
        ),
        seedDefaults: resources == null,
        seedCharacters: characters == null,
      );
    }

    final repositories = createRepositories();
    return AppDependencies._(
      reloadApplication: reloadApplication,
      backup: backup ?? LocalBackupRepository(),
      tokenizerProvider: tokenizerProvider,
      repositories: repositories,
      createRepositories: createRepositories,
      ownedRegex: ownedRegex,
      ownedPlugins: ownedPlugins,
      regex: regex ?? ownedRegex!,
      storageStats: storageStats ?? LocalStorageStatsRepository(),
    );
  }

  AppDependencies._({
    required Future<void> Function() reloadApplication,
    required BackupRepository backup,
    required this._repositories,
    required this._createRepositories,
    required this.tokenizerProvider,
    required this._ownedRegex,
    required this._ownedPlugins,
    required this.regex,
    required this.storageStats,
  }) {
    backupLifecycle = BackupLifecycleCoordinator(
      reloadApplication: reloadApplication,
      drainStorage: _drainBackupStorage,
    );
    backupViewModel = BackupViewModel(
      repository: backup,
      quiesce: _quiesceForBackup,
      onResume: _recoverBackupPause,
      onRestored: backupLifecycle.reloadAfterRestore,
    );
    _pendingGenerationWriters[_repositories] = _registerGenerationOwners(
      _repositories,
    );
    _publishGenerationWriters(_repositories);
  }

  AppRepositoryGeneration _repositories;
  final AppRepositoryGeneration Function({bool replacement})
  _createRepositories;
  final ChatWorldbookTokenizerProvider tokenizerProvider;
  final List<AppRepositoryGeneration> _retiredRepositories = [];
  final List<void Function()> _unregisterWriters = [];
  final Map<AppRepositoryGeneration, List<void Function()>>
  _pendingGenerationWriters = Map.identity();
  final IsolateRegexMatcher? _ownedRegex;
  final PluginInstallationRepository? _ownedPlugins;
  late final BackupLifecycleCoordinator backupLifecycle;
  late final BackupViewModel backupViewModel;
  Future<void>? _initialResourceSeed;
  Future<BackupWriterLease>? _usageExitLease;
  bool _disposed = false;

  UsageStatsGenerationProducer get generation => _repositories.generation;
  AppRepositoryGeneration get repositories => _repositories;
  CharacterRepository get characters => _repositories.characters;
  ChatSessionRepository get sessions => _repositories.sessions;
  ResourceCatalogRepository get resources => _repositories.resources;
  ResourceBackupService get resourceBackup => _repositories.resourceBackup;
  final RegexMatcher regex;
  PluginInstallationRepository get plugins => _repositories.plugins;
  ChatHistoryRepository get history => _repositories.history;
  ResourceExportRepository get resourceExports => _repositories.resourceExports;
  PluginSessionStateRepository get pluginStates => _repositories.pluginStates;
  MemoryRepository get memory => _repositories.memory;
  TrashRepository get trash => _repositories.trash;
  final StorageStatsRepository storageStats;

  /// 模型配置页的连接测试自带传输，不计入用量账本。
  final ModelConnectionTester connectionTester =
      const GenerationConnectionTester();
  UsageStatsRepository get usageStats => _repositories.usageStats;
  UsageStatsLifecycle? get usageStatsLifecycle =>
      _repositories.usageStatsLifecycle;

  List<void Function()> _registerGenerationOwners(
    AppRepositoryGeneration repositories,
  ) {
    final unregisterWriters = <void Function()>[];
    try {
      // HTTP 请求先停，cancel 同步登记用量；随后冻结账本与回收站。
      unregisterWriters.add(backupLifecycle.register(repositories.generation));
      final trashOwner = repositories.trashOwner;
      if (trashOwner != null) {
        unregisterWriters.add(backupLifecycle.registerStorage(trashOwner));
      }
      final usageOwner = repositories.usageStatsOwner;
      if (usageOwner != null) {
        unregisterWriters.add(backupLifecycle.registerStorage(usageOwner));
      }
      return unregisterWriters;
    } catch (_) {
      for (final unregister in unregisterWriters) {
        unregister();
      }
      rethrow;
    }
  }

  void _publishGenerationWriters(AppRepositoryGeneration repositories) {
    final writers = _pendingGenerationWriters.remove(repositories);
    if (writers == null) {
      throw StateError('Repository generation is not registered');
    }
    _unregisterWriters
      ..clear()
      ..addAll(writers);
  }

  void discardGenerationWriters(AppRepositoryGeneration repositories) {
    final writers = _pendingGenerationWriters.remove(repositories);
    if (writers == null) return;
    for (final unregister in writers) {
      unregister();
    }
  }

  Future<AppRepositoryGeneration> prepareReplacement() async {
    if (_disposed) throw StateError('Application dependencies are closed');
    if (!backupLifecycle.registry.replacementCommitted) {
      throw StateError('Replacement requires a committed restore');
    }
    // 提交后的旧代由恢复租约持续冻结，待旧外壳释放后再关闭连接。
    await closeRetiredRepositories();
    final next = _createRepositories(replacement: true);
    try {
      invalidateAfterRestore();
      await next.initialize();
      _pendingGenerationWriters[next] = _registerGenerationOwners(next);
      return next;
    } catch (_) {
      discardGenerationWriters(next);
      await discardReplacement(next);
      rethrow;
    }
  }

  AppRepositoryGeneration publishReplacement(AppRepositoryGeneration next) {
    if (_disposed) throw StateError('Application dependencies are closed');
    if (!backupLifecycle.registry.replacementCommitted) {
      throw StateError('Replacement lease is not held');
    }
    final old = _repositories;
    old.retireAfterRestore();
    // 注册全部成功后才发布，失败时当前仓库和外壳仍保持原来的冻结状态。
    final previousWriters = List<void Function()>.of(_unregisterWriters);
    _publishGenerationWriters(next);
    for (final unregister in previousWriters) {
      unregister();
    }
    _repositories = next;
    _initialResourceSeed = null;
    return old;
  }

  Future<void> discardReplacement(AppRepositoryGeneration next) =>
      closeRetiredGeneration(next);

  /// 调用方先完成对应外壳的释放；关闭失败时保留该代供恢复或退出重试。
  Future<void> closeRetiredGeneration(
    AppRepositoryGeneration repositories,
  ) async {
    if (identical(repositories, _repositories)) {
      throw StateError('Cannot discard the current repository generation');
    }
    if (!_retiredRepositories.contains(repositories)) {
      _retiredRepositories.add(repositories);
    }
    repositories.retireAfterRestore();
    discardGenerationWriters(repositories);
    await repositories.close();
    _retiredRepositories.remove(repositories);
  }

  Future<void> closeRetiredRepositories() async {
    Object? firstError;
    StackTrace? firstStack;
    for (final repositories in List<AppRepositoryGeneration>.of(
      _retiredRepositories,
    )) {
      try {
        await repositories.close();
        _retiredRepositories.remove(repositories);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }

  Future<void> closeRepositories() async {
    Object? firstError;
    StackTrace? firstStack;
    try {
      await closeRetiredRepositories();
    } catch (error, stack) {
      firstError = error;
      firstStack = stack;
    }
    try {
      await _repositories.close();
    } catch (error, stack) {
      firstError ??= error;
      firstStack ??= stack;
    }
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }

  Future<BackupWriterLease> quiesceForUsageExit() {
    final current = _usageExitLease;
    if (current != null) return current;
    if (backupViewModel.busy || backupLifecycle.paused) {
      return Future<BackupWriterLease>.error(StateError('Backup is active'));
    }
    // 冻结会同步通知页面，先安装退出租约，避免回调重入备份流程。
    final completion = Completer<BackupWriterLease>();
    _usageExitLease = completion.future;
    unawaited(
      backupLifecycle.quiesce().then<void>(
        completion.complete,
        onError: (Object error, StackTrace stack) {
          _usageExitLease = null;
          completion.completeError(error, stack);
        },
      ),
    );
    // 账本关闭失败后继续持有已取得的租约，供下次退出重试。
    return completion.future;
  }

  Future<BackupWriterLease> _quiesceForBackup() async {
    if (_usageExitLease != null) throw StateError('Application is exiting');
    return backupLifecycle.quiesce();
  }

  Future<void> _recoverBackupPause() async {
    if (_usageExitLease != null) throw StateError('Application is exiting');
    await backupLifecycle.recoverPause();
  }

  void seedInitialResources() {
    if (!_repositories.seedDefaults && !_repositories.seedCharacters) return;
    _initialResourceSeed ??= () async {
      if (_repositories.seedDefaults) {
        try {
          await NyxDefaultResources.seedIfEmptyInRepository(resources);
        } on Object {
          // 默认资源初始化失败不影响启动。
        }
      }
      if (_repositories.seedCharacters) {
        try {
          await NyxDefaultCharacters.seedIfNeeded(
            characters: characters,
            resources: resources,
          );
        } on Object {
          // 自带原生卡初始化失败不影响启动。
        }
      }
    }();
  }

  Future<void> _drainBackupStorage() async {
    await _initialResourceSeed;
    await BackupWriteBarrier.drain();
  }

  Future<void> initializeUsageStats() => _repositories.initialize();

  void invalidateAfterRestore() {
    LocalResourceCatalogRepository.invalidateAfterRestore();
    LocalCharacterRepository.invalidateAfterRestore();
    if (_ownedPlugins case final LocalPluginPackageRepository plugins) {
      plugins.invalidatePending();
    }
  }

  Future<void> dispose() async {
    if (!_disposed) {
      _disposed = true;
      backupViewModel.dispose();
      for (final unregister in _unregisterWriters) {
        unregister();
      }
      _unregisterWriters.clear();
    }
    try {
      await closeRepositories();
    } finally {
      if (_ownedPlugins case final LocalPluginPackageRepository plugins) {
        plugins.invalidatePending();
      }
      _ownedRegex?.close();
    }
  }
}
