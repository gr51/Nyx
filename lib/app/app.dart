// 组装应用导航、全局外观和首次引导，并将应用依赖交给各页面。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/app_locale_controller.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/data/repositories/local_background_image_repository.dart';
import 'package:nyx/features/appearance/data/repositories/local_custom_style_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/appearance_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/appearance/domain/repositories/custom_style_repository.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/appearance/presentation/widgets/custom_style_scope.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_preferences_scope.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_send_key_scope.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/library/data/services/character_resource_adopter.dart';
import 'package:nyx/features/library/data/services/imported_character_resources.dart';
import 'package:nyx/features/smart_import/data/services/character_import_files.dart';
import 'package:nyx/features/smart_import/data/services/resource_import_files.dart'
    as resource_import_files;
import 'package:nyx/features/smart_import/data/services/resource_import_files.dart'
    show ResourceImportFiles;
import 'package:nyx/features/chat_resources/domain/services/native_preset_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_backup_service.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_scope.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_configuration_exchange_repository.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_configuration_exchange_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/native_card_plugins/presentation/services/native_card_session_contribution.dart';
import 'package:nyx/features/onboarding/data/repositories/local_onboarding_repository.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/pages/onboarding_page.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_avatar_repository.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_exchange_repository.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_avatar_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar_image.dart';
import 'package:nyx/features/plugins/data/services/http_plugin_network_transport.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_files.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_view_model.dart';
import 'package:nyx/features/smart_import/presentation/widgets/character_import_sheet.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_feedback.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_sheet.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_scope.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_bookmark_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_transfer_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_global_variable_repository.dart';
import 'package:nyx/features/stories/data/services/local_readable_transcript_exporter.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/repositories/session_operation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_bookmark_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_transfer_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';
import 'package:nyx/features/stories/domain/repositories/readable_transcript_exporter.dart';
import 'package:nyx/features/stories/domain/repositories/global_variable_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/settings/domain/services/app_update_checker.dart';

import 'data/usage_stats_lifecycle_adapter.dart';
import 'di/app_dependencies.dart';
import 'di/app_providers.dart';
import 'di/app_shell_scope.dart';
import 'routes.dart';
import 'theme/app_theme.dart';
import 'widgets/nyx_entrance.dart';

class NyxApp extends StatefulWidget {
  const NyxApp({
    super.key,
    this.entranceReady,
    this.characterRepository,
    this.characterImportFiles = const CharacterImportFiles(),
    this.testCharacterCatalog,
    this.personaExchange = const LocalPersonaExchangeRepository(),
    this.modelConfigurationExchange =
        const LocalModelConfigurationExchangeRepository(),
    this.historyRepository,
    this.bookmarkRepository = const LocalChatBookmarkRepository(),
    this.transferRepository = const LocalChatTransferRepository(),
    this.transcriptExporter = const LocalReadableTranscriptExporter(),
    this.onboardingRepository = const LocalOnboardingRepository(),
    this.modelConnectionRepository = const LocalModelConnectionRepository(),
    this.chatGenerationRepository,
    this.chatSessionRepository,
    this.tableRepository,
    this.ruleRepository,
    this.cardStorageRepository,
    this.sessionOperationRepository,
    this.globalVariableRepository = const LocalGlobalVariableRepository(),
    this.resourceRepository,
    this.resourceExportRepository,
    this.resourceBackupService,
    this.pickQuickPhraseImport = resource_import_files.pickQuickPhraseImport,
    this.resourceImportFiles = const ResourceImportFiles(),
    this.presetCompatibility = const NativePresetCompatibility(),
    this.regexMatcher,
    this.pluginPackageRepository,
    this.pluginStateRepository,
    this.appearanceRepository,
    this.backgroundImageRepository = const LocalBackgroundImageRepository(),
    this.customStyleRepository = const LocalCustomStyleRepository(),
    this.personaRepository = const LocalPersonaRepository(),
    this.personaAvatarRepository = const LocalPersonaAvatarRepository(),
    this.backupRepository,
    this.memoryRepository,
    this.trashRepository,
    this.storageStatsRepository,
    this.usageStatsRepository,
    this.tokenizerProvider = const UnsupportedChatWorldbookTokenizerProvider(),
  });

  final Future<void>? entranceReady;
  final CharacterRepository? characterRepository;
  final CharacterImportFiles characterImportFiles;
  final ReadOnlyCharacterCatalog? testCharacterCatalog;
  final PersonaExchangeRepository? personaExchange;
  final ModelConfigurationExchangeRepository? modelConfigurationExchange;
  final ChatHistoryRepository? historyRepository;
  final ChatBookmarkRepository? bookmarkRepository;
  final ChatTransferRepository? transferRepository;
  final ReadableTranscriptExporter? transcriptExporter;
  final OnboardingRepository onboardingRepository;
  final ModelConnectionRepository modelConnectionRepository;
  final ChatGenerationRepository? chatGenerationRepository;
  final ChatSessionRepository? chatSessionRepository;
  final TableRepository? tableRepository;
  final RuleRepository? ruleRepository;
  final CardStorageRepository? cardStorageRepository;
  final SessionOperationRepository? sessionOperationRepository;
  final GlobalVariableRepository globalVariableRepository;
  final ResourceCatalogRepository? resourceRepository;
  final ResourceExportRepository? resourceExportRepository;
  final ResourceBackupService? resourceBackupService;
  final Future<QuickPhraseImportPreview?> Function()? pickQuickPhraseImport;
  final ResourceImportFiles resourceImportFiles;
  final PresetCompatibility presetCompatibility;

  /// 为空时在应用自己的后台 isolate 里匹配。
  final RegexMatcher? regexMatcher;
  final PluginInstallationRepository? pluginPackageRepository;
  final PluginSessionStateRepository? pluginStateRepository;
  final PersonaRepository personaRepository;

  /// 聊天消息中的人设头像从这里读取。
  final PersonaAvatarRepository personaAvatarRepository;

  /// 为空时外观只在本次运行内生效。
  final AppearanceRepository? appearanceRepository;
  final BackgroundImageRepository backgroundImageRepository;
  final CustomStyleRepository customStyleRepository;
  final BackupRepository? backupRepository;
  final MemoryRepository? memoryRepository;
  final TrashRepository? trashRepository;
  final StorageStatsRepository? storageStatsRepository;
  final UsageStatsRepository? usageStatsRepository;
  final ChatWorldbookTokenizerProvider tokenizerProvider;

  @override
  State<NyxApp> createState() => _NyxAppState();
}

class _NyxAppState extends State<NyxApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _localeController = AppLocaleController();
  late final AppDependencies _dependencies;
  late final UsageStatsLifecycleAdapter? _usageStatsLifecycle;
  ChatGenerationRepository get _generation => _dependencies.generation;
  late AppShellScope _shell;
  late final Future<void> _entranceReady;
  int _shellEpoch = 0;
  bool _importSheetOpen = false;
  ({
    AppShellScope? shell,
    Future<void> shellDisposal,
    AppRepositoryGeneration repositories,
    bool published,
  })?
  _pendingRestoreCleanup;

  OnboardingViewModel get _onboarding => _shell.onboarding;

  AppShellScope _createShellScope({AppRepositoryGeneration? repositories}) =>
      AppShellScope(
        appearanceRepository: widget.appearanceRepository,
        backgroundImageRepository: widget.backgroundImageRepository,
        customStyleRepository: widget.customStyleRepository,
        onboardingRepository: widget.onboardingRepository,
        characters: repositories?.characters ?? _dependencies.characters,
        connections: widget.modelConnectionRepository,
        tables: widget.tableRepository,
        rules: widget.ruleRepository,
        cardStorage: widget.cardStorageRepository,
        sessionOperations: widget.sessionOperationRepository,
        plugins: _dependencies.plugins,
        pluginStates: _dependencies.pluginStates,
      );

  @override
  void initState() {
    super.initState();
    _dependencies = AppDependencies(
      reloadApplication: _reloadAfterBackupRestore,
      characters: widget.characterRepository,
      sessions: widget.chatSessionRepository,
      history: widget.historyRepository,
      resources: widget.resourceRepository,
      resourceExports: widget.resourceExportRepository,
      resourceBackup: widget.resourceBackupService,
      regex: widget.regexMatcher,
      plugins: widget.pluginPackageRepository,
      pluginStates: widget.pluginStateRepository,
      backup: widget.backupRepository,
      memory: widget.memoryRepository,
      trash: widget.trashRepository,
      storageStats: widget.storageStatsRepository,
      usageStats: widget.usageStatsRepository,
      generation: widget.chatGenerationRepository,
      tokenizerProvider: widget.tokenizerProvider,
    );
    unawaited(_seedDebugModelConfiguration());
    if (kDebugMode) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_debugAutoImport()),
      );
    }
    final usageLifecycle = _dependencies.usageStatsLifecycle;
    _usageStatsLifecycle = usageLifecycle == null
        ? null
        : UsageStatsLifecycleAdapter(
            lifecycle: usageLifecycle,
            // 先冻结生成并等待已接纳操作结束，再排空账本。
            stopProducers: _stopUsageProducers,
            onFailure: _reportUsageLifecycleFailure,
            canFlush: () => !_dependencies.backupLifecycle.paused,
            closeRepositories: _dependencies.closeRepositories,
          );
    _usageStatsLifecycle?.attach();
    unawaited(
      _dependencies.repositories.initialize().catchError((Object _) {
        _reportUsageLifecycleFailure('initialize');
      }),
    );
    _shell = _createShellScope();
    _shell.registerWriters(_dependencies.backupLifecycle.register);
    // 入场遮罩揭开前读完已保存的外观，避免首页先以默认主题闪现。
    _entranceReady = _shell.load(entranceReady: widget.entranceReady);
    _dependencies.seedInitialResources();
    unawaited(_checkUpdateOnLaunch());
  }

  Future<void> _checkUpdateOnLaunch() async {
    final info = await AppUpdateChecker.checkOnLaunch();
    if (info == null || !mounted) return;
    try {
      await _entranceReady;
    } on Object {
      return;
    }
    await Future<void>.delayed(NyxEntrance.duration);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    final s = NyxStrings.of(navContext);
    ScaffoldMessenger.of(navContext).showSnackBar(
      SnackBar(
        content: Text(
          s.text(
            '发现新版本 ${info.latestVersion}，前往设置页查看',
            'New version ${info.latestVersion} available. Check Settings.',
          ),
        ),
        action: SnackBarAction(
          label: s.text('查看', 'View'),
          onPressed: () {
            _navigatorKey.currentState?.pushNamed<void>(NyxRoutes.settings);
          },
        ),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Future<void> _reloadAfterBackupRestore() async {
    // 发布后的关闭失败只重试清理，不再重建外壳或复用已退役的仓库。
    if (await _finishRestoreCleanup()) return;
    final previous = _shell;
    await previous.chatPersistence.close();
    if (!mounted) throw StateError('Application is disposed');
    final repositories = await _dependencies.prepareReplacement();
    AppShellScope? next;
    var published = false;
    try {
      final replacement = _createShellScope(repositories: repositories);
      next = replacement;
      replacement.registerWriters(_dependencies.backupLifecycle.register);
      await replacement.load();
      if (!mounted) throw StateError('Application is disposed');
      setState(() {
        final retired = _dependencies.publishReplacement(repositories);
        _shell = replacement;
        _shellEpoch++;
        published = true;
        // 保存外壳和唯一一次 dispose 的 Future，失败后不丢失资源或重复 dispose。
        _pendingRestoreCleanup = (
          shell: previous,
          shellDisposal: Future<void>.sync(previous.dispose),
          repositories: retired,
          published: true,
        );
      });
      // 备份页保留恢复重试入口；关闭时 _closeBackupPage 清理捕获旧代的路由。
      await _finishRestoreCleanup();
    } catch (_) {
      if (!published) {
        final discarded = next;
        _pendingRestoreCleanup = (
          shell: discarded,
          shellDisposal: discarded == null
              ? Future<void>.value()
              : Future<void>.sync(discarded.dispose),
          repositories: repositories,
          published: false,
        );
        await _finishRestoreCleanup();
      }
      rethrow;
    }
  }

  Future<bool> _finishRestoreCleanup() async {
    final pending = _pendingRestoreCleanup;
    if (pending == null) return false;
    await pending.shellDisposal;
    if (pending.published) {
      final lifecycle = _dependencies.usageStatsLifecycle;
      if (mounted && lifecycle != null) {
        _usageStatsLifecycle?.replaceLifecycle(lifecycle);
      }
      await _dependencies.closeRetiredGeneration(pending.repositories);
      if (mounted) await WidgetsBinding.instance.endOfFrame;
    } else {
      // 恢复加载期间退出应用也必须关闭未发布代，不能因已卸载跳过清理。
      await _dependencies.discardReplacement(pending.repositories);
    }
    _pendingRestoreCleanup = null;
    return pending.published;
  }

  void _closeBackupPage() {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    if (_dependencies.backupViewModel.restoreCommitted) {
      navigator.popUntil((route) => route.isFirst);
    } else {
      navigator.maybePop();
    }
  }

  Future<void> _stopUsageProducers() async {
    await _dependencies.quiesceForUsageExit();
  }

  void _reportUsageLifecycleFailure(String operation) {
    developer.log('用量账本生命周期操作失败：$operation', name: 'Nyx.usage');
  }

  Future<void> _shutdownApp() async {
    final usageLifecycle = _usageStatsLifecycle;
    if (usageLifecycle != null) {
      try {
        await usageLifecycle.drainShutdown();
      } catch (_) {
        _reportUsageLifecycleFailure('shutdown');
        return;
      }
    }
    try {
      final pending = _pendingRestoreCleanup;
      if (pending != null) {
        await pending.shellDisposal;
        await _dependencies.closeRetiredGeneration(pending.repositories);
        _pendingRestoreCleanup = null;
      }
    } finally {
      try {
        await _shell.dispose();
      } finally {
        await _dependencies.dispose();
      }
    }
  }

  @override
  void dispose() {
    _shell.pluginImports.dispose();
    _usageStatsLifecycle?.dispose();
    unawaited(_shutdownApp());
    super.dispose();
  }

  void _reopenOnboarding() {
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    _onboarding.reopen();
  }

  Future<void> _browseForOnboarding() => _onboarding.runSetup(() async {
    final character = await _navigatorKey.currentState
        ?.pushNamed<CharacterCard>(NyxRoutes.characters);
    if (mounted && character != null) {
      await _onboarding.selectCharacter(character);
    }
  });

  Future<void> _importForOnboarding() => _onboarding.runSetup(() async {
    final saved = await _showCharacterImport();
    if (!mounted || saved == null) return;
    await _onboarding.selectCharacter(saved.card);
  });

  Future<void> _configureModelForOnboarding() => _onboarding.runSetup(() async {
    await _navigatorKey.currentState?.pushNamed<void>(NyxRoutes.modelSettings);
    if (mounted) await _onboarding.refreshModel();
  });

  /// 仅调试构建：文档目录存在 debug-model.json 时直接写入模型配置，
  /// 避免模拟器表单输入不可用导致无法验证生成链路。
  Future<void> _seedDebugModelConfiguration() async {
    if (!kDebugMode) return;
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/debug-model.json');
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, Object?>) return;
      final baseUrl = raw['baseUrl'];
      final apiKey = raw['apiKey'];
      final modelId = raw['modelId'];
      if (baseUrl is! String ||
          apiKey is! String ||
          modelId is! String ||
          baseUrl.isEmpty ||
          apiKey.isEmpty ||
          modelId.isEmpty) {
        return;
      }
      final repository = widget.modelConnectionRepository;
      final current = await repository.loadConfiguration();
      final existing = current.providers
          .where((item) => item.modelIds.contains(modelId))
          .firstOrNull;
      final provider = existing ??
          ModelProvider(
            id: 'provider-debug',
            name: 'debug',
            baseUrl: baseUrl,
            apiKey: apiKey,
            modelIds: [modelId],
          );
      await repository.commitConfiguration(
        ModelConfiguration(
          revision: current.revision,
          providers: [
            for (final item in current.providers)
              if (item.id != provider.id) item,
            provider,
          ],
          groups: current.groups,
          currentTarget: DirectModelTarget(
            ModelReference(providerId: provider.id, modelId: modelId),
          ),
          contextTokens: current.contextTokens,
        ),
        expectedRevision: current.revision,
      );
      try {
        final directory = await getApplicationDocumentsDirectory();
        await File('${directory.path}/debug-model-result.json').writeAsString(
          'ok',
          flush: true,
        );
      } on Object {
        // 调试辅助写回失败不影响启动。
      }
      if (mounted) {
        _onModelConfigurationChanged(
          await repository.loadConfiguration(),
        );
      }
    } on Object {
      // 调试辅助失败不影响启动。
    }
  }

  void _onModelConfigurationChanged(ModelConfiguration configuration) {
    if (!mounted || _onboarding.phase != OnboardingPhase.welcome) return;
    final label = configuration.label(configuration.currentTarget);
    if (label != null) {
      _onboarding.setConfiguredModel(label);
    } else {
      _onboarding.refreshModel();
    }
  }

  Future<void> _showImportPreview() async {
    if (_importSheetOpen) {
      return;
    }
    final files = const SmartImportFiles();
    final model = SmartImportViewModel(
      pickFile: pickLocalFile,
      inspect: files.inspect,
      prepareResources: files.prepareResources,
      characters: _dependencies.characters,
      catalog: _dependencies.resources,
      adoptCharacter: CharacterResourceAdopter(_dependencies.resources).adopt,
    );
    final SmartImportResult? result;
    try {
      result = await _showImportSheet<SmartImportResult>(
        SmartImportSheet(
          viewModel: model,
          onOpenDedicated: (kind) {
            final route = switch (kind) {
              SmartImportKind.plugin => NyxRoutes.plugins,
              SmartImportKind.modelConfiguration => NyxRoutes.modelSettings,
              _ => null,
            };
            if (route case final destination?) {
              _navigatorKey.currentState?.pushNamed<void>(destination);
            }
          },
        ),
      );
    } finally {
      model.dispose();
    }
    if (mounted && result != null) {
      _showImportFeedback(result);
    }
  }

  void _showImportFeedback(SmartImportResult result) {
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      smartImportFeedback(
        result: result,
        onRetry: _showImportPreview,
        onView: () => _viewImported(result),
        s: NyxStrings.of(context),
      ),
    );
  }

  void _viewImported(SmartImportResult result) {
    if (!mounted) {
      return;
    }
    final route = switch (result.kind) {
      SmartImportKind.character => NyxRoutes.characters,
      SmartImportKind.preset => NyxRoutes.presets,
      SmartImportKind.worldbook => NyxRoutes.lorebooks,
      SmartImportKind.regex => NyxRoutes.regex,
      SmartImportKind.quickPhrase => NyxRoutes.quickPhrases,
      _ => NyxRoutes.studio,
    };
    // The library returns a card on selection; viewing imports never consumes
    // that result as a request to switch the current conversation.
    if (result.kind == SmartImportKind.character) {
      _navigatorKey.currentState?.pushNamed<CharacterCard>(route);
    } else {
      _navigatorKey.currentState?.pushNamed<void>(route);
    }
  }

  Future<void> _debugAutoImport() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final marker = File('${directory.path}/debug-auto-import');
      if (!await marker.exists()) return;
      await marker.delete();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      await _showCharacterImport();
    } on Object {
      // 调试自动导入失败不影响启动。
    }
  }

  Future<SavedCharacter?> _showCharacterImport() async {
    final context = _navigatorKey.currentContext;
    if (context == null) return null;
    final messenger = ScaffoldMessenger.maybeOf(context);
    var worldbookLost = false;
    var regexLost = false;
    var catalogResourcesLost = false;
    final saved = await _showImportSheet<SavedCharacter>(
      CharacterImportSheet(
        pickCard: widget.characterImportFiles.pickCard,
        pickPortrait: widget.characterImportFiles.pickPortrait,
        repository: _dependencies.characters,
        afterSave: (draft) async {
          try {
            await adoptImportedCharacterResources(
              _dependencies.resources,
              draft,
            );
          } catch (_) {
            catalogResourcesLost = true;
          }
          try {
            final adoption = await CharacterResourceAdopter(
              _dependencies.resources,
            ).adopt(draft);
            worldbookLost = adoption.worldbookLost;
            regexLost = adoption.regexLost;
          } catch (_) {
            worldbookLost = draft.card.hasLorebook;
            regexLost = true;
          }
        },
      ),
      enableDrag: false,
    );
    if (saved != null &&
        mounted &&
        context.mounted &&
        (messenger?.mounted ?? false)) {
      final s = NyxStrings.of(context);
      final outcome = saved.added
          ? s.text('已导入 ${saved.card.name}', 'Imported ${saved.card.name}')
          : s.text('角色卡已在角色库中', 'Character card is already in the library');
      final lost = [
        if (worldbookLost) s.text('世界书', 'Worldbook'),
        if (regexLost) s.text('正则', 'Regex'),
        if (catalogResourcesLost) s.text('附带资源', 'Attached resources'),
      ];
      messenger!.showSnackBar(
        SnackBar(
          content: Text(
            lost.isNotEmpty
                ? s.text(
                    '$outcome，${lost.join('、')}未能完整导入',
                    '$outcome. Could not fully import: ${lost.join(', ')}',
                  )
                : outcome,
          ),
          action: lost.isNotEmpty
              ? SnackBarAction(
                  label: s.text('重新导入', 'Import again'),
                  onPressed: () {
                    _showCharacterImport();
                  },
                )
              : null,
        ),
      );
    }
    return saved;
  }

  Future<T?> _showImportSheet<T>(Widget child, {bool enableDrag = true}) async {
    final context = _navigatorKey.currentContext;
    if (context == null || _importSheetOpen) return null;
    _importSheetOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion = NyxMotion.reduced(context);
    try {
      return await showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: enableDrag,
        showDragHandle: enableDrag,
        barrierLabel: NyxStrings.tr(context, '关闭导入预览', 'Close import preview'),
        constraints: const BoxConstraints(maxWidth: 560),
        sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
        builder: (context) => child,
      );
    } finally {
      _importSheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      appDependenciesProvider.overrideWithValue(_dependencies),
      appShellProvider.overrideWithValue(_shell),
    ],
    child: PresetCompatibilityScope(
      compatibility: widget.presetCompatibility,
      child: _buildShell(),
    ),
  );

  Widget _buildShell() {
    final shell = _shell;
    final dependencies = _dependencies;
    return ListenableBuilder(
      listenable: Listenable.merge([shell.appearance, _localeController]),
      child: _NyxHome(
        key: ValueKey(_shellEpoch),
        entranceReady: _entranceReady,
        onImport: _showCharacterImport,
        onOnboardingImport: _importForOnboarding,
        onOnboardingBrowse: _browseForOnboarding,
        onOnboardingModel: _configureModelForOnboarding,
        connections: widget.modelConnectionRepository,
        generation: _generation,
        globalVariables: widget.globalVariableRepository,
        bookmarks: widget.bookmarkRepository,
        transfer: widget.transferRepository,
        transcriptExporter: widget.transcriptExporter,
        personas: widget.personaRepository,
        personaAvatars: widget.personaAvatarRepository,
      ),
      builder: (context, home) {
        final appearance = shell.appearance.value;
        return MaterialApp(
          navigatorKey: _navigatorKey,
          builder: (context, child) {
            final scoped = ChatPreferencesScope(
              immersiveMode: shell.appearance.immersiveMode,
              confirmations: shell.appearance.confirmations,
              child: ChatSendKeyScope(
                sendKey: shell.appearance.sendKey,
                child: CustomStyleScope(
                  controller: shell.customStyle,
                  child: BackgroundImageScope(
                    controller: shell.backgrounds,
                    child: SpeechInputHost(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            );
            return scoped;
          },
          title: 'Nyx',
          debugShowCheckedModeBanner: false,
          locale: _localeController.value.toLocale(),
          supportedLocales: NyxStrings.supportedLocales,
          localeResolutionCallback: NyxStrings.resolveLocale,
          localizationsDelegates: const [
            NyxStrings.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: buildNyxTheme(shell.appearance.tokensFor(Brightness.light)),
          darkTheme: buildNyxTheme(shell.appearance.tokensFor(Brightness.dark)),
          themeMode: appearance.mode,
          themeAnimationDuration: const Duration(milliseconds: 220),
          themeAnimationCurve: Curves.easeOutCubic,
          routes: NyxRoutes.builders(
            appearance: shell.appearance,
            localeController: _localeController,
          backupViewModel: dependencies.backupViewModel,
          onCloseBackup: _closeBackupPage,
          memoryRepository: dependencies.memory,
          registerBackupWriter: dependencies.backupLifecycle.register,
          trashRepository: dependencies.trash,
          storageStatsRepository: dependencies.storageStats,
          usageStatsRepository: dependencies.usageStats,
          onOpenOnboarding: _reopenOnboarding,
          onImport: _showImportPreview,
          onImportCharacter: _showCharacterImport,
          pickCharacterPortrait: widget.characterImportFiles.pickPortrait,
          characterRepository: dependencies.characters,
          testCharacterCatalog: widget.testCharacterCatalog,
          personaExchange: widget.personaExchange,
          modelConfigurationExchange: widget.modelConfigurationExchange,
          resourceRepository: dependencies.resources,
          resourceExportRepository: dependencies.resourceExports,
          resourceBackupService: dependencies.resourceBackup,
          pickQuickPhraseImport: widget.pickQuickPhraseImport,
          onImportResourceWithLease: widget.resourceImportFiles.pickWithLease,
          regexMatcher: dependencies.regex,
          pluginPackageRepository: dependencies.plugins,
          personaRepository: widget.personaRepository,
          modelConnectionRepository: widget.modelConnectionRepository,
          modelConnectionTester: dependencies.connectionTester,
          chatGenerationRepository: _generation,
          chatSessionRepository: dependencies.sessions,
          onModelConfigurationChanged: _onModelConfigurationChanged,
          onSelectCharacter: (character) =>
              _navigatorKey.currentState?.pop<CharacterCard>(character),
        ),
          home: home,
        );
      },
    );
  }
}

class _NyxHome extends ConsumerWidget {
  const _NyxHome({
    super.key,
    required this.onImport,
    required this.onOnboardingImport,
    required this.onOnboardingBrowse,
    required this.onOnboardingModel,
    required this.connections,
    required this.generation,
    required this.globalVariables,
    required this.bookmarks,
    required this.transfer,
    required this.transcriptExporter,
    required this.personas,
    required this.personaAvatars,
    this.entranceReady,
  });

  final Future<void>? entranceReady;
  final VoidCallback onImport;
  final VoidCallback onOnboardingImport;
  final VoidCallback onOnboardingBrowse;
  final VoidCallback onOnboardingModel;
  final ModelConnectionRepository connections;
  final ChatGenerationRepository generation;
  final GlobalVariableRepository globalVariables;
  final ChatBookmarkRepository? bookmarks;
  final ChatTransferRepository? transfer;
  final ReadableTranscriptExporter? transcriptExporter;
  final PersonaRepository personas;
  final PersonaAvatarRepository personaAvatars;

  void _go(BuildContext context, String route) {
    Navigator.of(context).pushNamed(route);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shell = ref.watch(appShellProvider);
    final dependencies = ref.watch(appDependenciesProvider);
    final onboarding = shell.onboarding;
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final theme = Theme.of(context);
    final overlayStyle =
        (theme.brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
            );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: TickerMode(
          enabled: isCurrent,
          child: ExcludeFocus(
            excluding: !isCurrent,
            child: NyxEntrance(
              ready: entranceReady,
              backgroundColor: theme.scaffoldBackgroundColor,
              background: const SizedBox.expand(),
              child: ListenableBuilder(
                listenable: onboarding,
                builder: (context, _) => switch (onboarding.phase) {
                  OnboardingPhase.loading => const SizedBox.expand(),
                  OnboardingPhase.welcome => OnboardingPage(
                    viewModel: onboarding,
                    onImport: onOnboardingImport,
                    onBrowse: onOnboardingBrowse,
                    onConfigureModel: onOnboardingModel,
                  ),
                  OnboardingPhase.complete => _buildChat(
                    context,
                    shell,
                    dependencies,
                  ),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChat(
    BuildContext context,
    AppShellScope shell,
    AppDependencies dependencies,
  ) => PersonaAvatarScope(
    repository: personaAvatars,
    child: ChatPage(
      initialCharacter: shell.onboarding.selectedCharacter,
      connectionRepository: connections,
      generationRepository: generation,
      sessionRepository: dependencies.sessions,
      tableRepository: shell.chatPersistence.tables,
      ruleRepository: shell.chatPersistence.rules,
      cardStorageRepository: shell.chatPersistence.cardStorage,
      sessionOperationRepository: shell.chatPersistence.sessionOperations,
      globalVariableRepository: globalVariables,
      historyRepository: dependencies.history,
      bookmarkRepository: bookmarks,
      transferRepository: transfer,
      transcriptExporter: transcriptExporter,
      characterRepository: dependencies.characters,
      resourceRepository: dependencies.resources,
      regexMatcher: dependencies.regex,
      personaRepository: personas,
      memoryRepository: dependencies.memory,
      memoryVectors: shell.memoryVectors.indexer,
      pluginPackageRepository: dependencies.plugins,
      pluginStateRepository: dependencies.pluginStates,
      sessionContributionFactory: NativeCardSessionContribution.new,
      pluginNetworkTransport: const HttpPluginNetworkTransport(),
      registerBackupWriter: dependencies.backupLifecycle.register,
      tokenizerProvider: dependencies.tokenizerProvider,
      onOpenCharacters: () =>
          Navigator.of(context)
              .pushNamed<CharacterCard>(NyxRoutes.characters),
      onOpenStudio: () => _go(context, NyxRoutes.studio),
      appearanceDefaults: shell.appearance.value,
      onOpenImport: onImport,
    ),
  );
}
