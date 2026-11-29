// 组装应用导航与共享仓库，并把本机会话存储注入聊天页面。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/appearance/domain/repositories/appearance_repository.dart';
import 'package:nyx/features/appearance/data/repositories/local_background_image_repository.dart';
import 'package:nyx/features/appearance/data/repositories/local_custom_style_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/custom_style_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';
import 'package:nyx/features/appearance/presentation/view_models/custom_style_view_model.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/appearance/presentation/widgets/custom_style_scope.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_export_repository.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_quick_phrase_exchange_repository.dart'
    as quick_phrase_files;
import 'package:nyx/features/chat_resources/data/services/local_resource_backup_service.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_backup_service.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_regex_matcher.dart';
import 'package:nyx/features/chat_resources/data/services/nyx_default_resources.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_import_files.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_exchange_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_configuration_exchange_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_configuration_exchange_repository.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/onboarding/data/repositories/local_onboarding_repository.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/pages/onboarding_page.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/smart_import/presentation/widgets/character_import_sheet.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_sheet.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_feedback.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_files.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_view_model.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_global_variable_repository.dart';
import 'package:nyx/features/stories/domain/variables/global_variable_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_history_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_bookmark_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_bookmark_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_transfer_repository.dart';
import 'package:nyx/features/stories/data/services/local_readable_transcript_exporter.dart';
import 'package:nyx/features/stories/domain/repositories/chat_transfer_repository.dart';
import 'package:nyx/features/stories/domain/repositories/readable_transcript_exporter.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/backup/data/repositories/local_backup_repository.dart';
import 'package:nyx/features/backup/data/services/backup_write_barrier.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/presentation/services/backup_lifecycle_coordinator.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';
import 'package:nyx/features/memory/data/repositories/local_memory_repository.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/storage_stats/data/repositories/local_storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/tavern_kernel/presentation/view_models/kernel_diagnostics_view_model.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/usage_stats/data/repositories/local_usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';

import 'data/chat_persistence_owner.dart';
import 'routes.dart';
import 'theme/app_theme.dart';
import 'theme/nyx_appearance_controller.dart';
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
    this.chatGenerationRepository = const HttpChatGenerationRepository(),
    this.chatSessionRepository,
    this.tableRepository,
    this.ruleRepository,
    this.cardStorageRepository,
    this.globalVariableRepository = const LocalGlobalVariableRepository(),
    this.resourceRepository,
    this.resourceExportRepository,
    this.resourceBackupService,
    this.pickQuickPhraseImport = quick_phrase_files.pickQuickPhraseImport,
    this.resourceImportFiles = const ResourceImportFiles(),
    this.regexMatcher,
    this.pluginPackageRepository,
    this.pluginStateRepository,
    this.appearanceRepository,
    this.backgroundImageRepository = const LocalBackgroundImageRepository(),
    this.customStyleRepository = const LocalCustomStyleRepository(),
    this.personaRepository = const LocalPersonaRepository(),
    this.backupRepository,
    this.memoryRepository,
    this.trashRepository,
    this.storageStatsRepository,
    this.usageStatsRepository,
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
  final ChatGenerationRepository chatGenerationRepository;
  final ChatSessionRepository? chatSessionRepository;
  final TableRepository? tableRepository;
  final RuleRepository? ruleRepository;
  final CardStorageRepository? cardStorageRepository;
  final GlobalVariableRepository globalVariableRepository;
  final ResourceCatalogRepository? resourceRepository;
  final ResourceExportRepository? resourceExportRepository;
  final ResourceBackupService? resourceBackupService;
  final Future<QuickPhraseImportPreview?> Function()? pickQuickPhraseImport;
  final ResourceImportFiles resourceImportFiles;

  /// 为空时在应用自己的后台 isolate 里匹配。
  final RegexMatcher? regexMatcher;
  final PluginPackageRepository? pluginPackageRepository;
  final PluginSessionStateRepository? pluginStateRepository;
  final PersonaRepository personaRepository;

  /// 为空时外观只在本次运行内生效。
  final AppearanceRepository? appearanceRepository;
  final BackgroundImageRepository backgroundImageRepository;
  final CustomStyleRepository customStyleRepository;
  final BackupRepository? backupRepository;
  final MemoryRepository? memoryRepository;
  final TrashRepository? trashRepository;
  final StorageStatsRepository? storageStatsRepository;
  final UsageStatsRepository? usageStatsRepository;

  @override
  State<NyxApp> createState() => _NyxAppState();
}

class _NyxAppState extends State<NyxApp> {
  int _shellEpoch = 0;
  late NyxAppearanceController _appearance = NyxAppearanceController(
    repository: widget.appearanceRepository,
  );
  late BackgroundImageViewModel _backgroundImages = BackgroundImageViewModel(
    widget.backgroundImageRepository,
  );
  late CustomStyleViewModel _customStyle = CustomStyleViewModel(
    repository: widget.customStyleRepository,
  );
  late ChatPersistenceOwner _chatPersistence = _createChatPersistence();
  late final _characters = widget.characterRepository ??
      LocalCharacterRepository(trashRepository: _trashRepository);
  late final _sessions = widget.chatSessionRepository ??
      LocalChatSessionRepository(trashRepository: _trashRepository);
  late final _resources = widget.resourceRepository ??
      LocalResourceCatalogRepository(trashRepository: _trashRepository);
  late final ResourceExportRepository _resourceExports =
      widget.resourceExportRepository ?? LocalResourceExportRepository();
  late final ResourceBackupService _resourceBackup =
      widget.resourceBackupService ?? LocalResourceBackupService(_resources);
  late final ChatHistoryRepository _history =
      widget.historyRepository ?? LocalChatHistoryRepository();
  late final _plugins =
      widget.pluginPackageRepository ?? LocalPluginPackageRepository();
  late final PluginSessionStateRepository _pluginStates =
      widget.pluginStateRepository ?? LocalPluginSessionStateRepository();
  IsolateRegexMatcher? _ownRegex;
  late final RegexMatcher _regex =
      widget.regexMatcher ?? (_ownRegex = IsolateRegexMatcher());
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _kernelDiagnostics = KernelDiagnosticsViewModel();
  bool _importSheetOpen = false;
  late OnboardingViewModel _onboarding = _createOnboarding();
  late final BackupRepository _backupRepository =
      widget.backupRepository ?? LocalBackupRepository();
  late final MemoryRepository _memoryRepository =
      widget.memoryRepository ?? const LocalMemoryRepository();
  late final TrashRepository _trashRepository =
      widget.trashRepository ?? LocalTrashRepository();
  late final StorageStatsRepository _storageStatsRepository =
      widget.storageStatsRepository ?? LocalStorageStatsRepository();
  late final UsageStatsRepository _usageStatsRepository =
      widget.usageStatsRepository ?? LocalUsageStatsRepository();
  late final BackupLifecycleCoordinator _backupLifecycle =
      BackupLifecycleCoordinator(
        reloadApplication: _reloadAfterBackupRestore,
        drainStorage: _drainBackupStorage,
      );
  late final BackupViewModel _backupViewModel = BackupViewModel(
    repository: _backupRepository,
    quiesce: _backupLifecycle.quiesce,
    onResume: _backupLifecycle.recoverPause,
    onRestored: _backupLifecycle.reloadAfterRestore,
  );
  VoidCallback? _unregisterAppearanceWriter;
  VoidCallback? _unregisterBackgroundWriter;
  VoidCallback? _unregisterCustomStyleWriter;
  VoidCallback? _unregisterChatPersistence;
  late final Future<void> _entranceReady;
  Future<void>? _initialResourceSeed;

  ChatPersistenceOwner _createChatPersistence() => ChatPersistenceOwner(
    tables: widget.tableRepository,
    rules: widget.ruleRepository,
    cardStorage: widget.cardStorageRepository,
  );

  Future<void> _drainBackupStorage() async {
    await _initialResourceSeed;
    await BackupWriteBarrier.drain();
  }

  OnboardingViewModel _createOnboarding() => OnboardingViewModel(
    repository: widget.onboardingRepository,
    characters: _characters,
    loadConfiguredModel: () async {
      final configuration = await widget.modelConnectionRepository
          .loadConfiguration();
      ModelConfigurationValidation.check(configuration);
      return configuration.label(configuration.currentTarget);
    },
  );

  @override
  void initState() {
    super.initState();
    _unregisterAppearanceWriter = _backupLifecycle.register(_appearance);
    _unregisterBackgroundWriter = _backupLifecycle.register(_backgroundImages);
    _unregisterCustomStyleWriter = _backupLifecycle.register(_customStyle);
    _unregisterChatPersistence = _backupLifecycle.register(_chatPersistence);
    // 入场遮罩揭开前读完已保存的外观，避免首页先以默认主题闪现。
    _entranceReady = Future.wait<void>([
      _onboarding.load(),
      _appearance.ready,
      _backgroundImages.ready,
      _customStyle.load(),
      ?widget.entranceReady,
    ]).then<void>((_) {});
    if (widget.resourceRepository == null) {
      _initialResourceSeed = NyxDefaultResources.seedIfEmpty(
          _resources.load,
          _resources.append,
          _resources.setDefaultPreset,
        ).then<void>((_) {}, onError: (Object _, StackTrace _) {});
    }
  }

  Future<void> _reloadAfterBackupRestore() async {
    // 旧仓库已退役；先排空并关闭共享连接，再暴露恢复后的仓库。
    await _chatPersistence.close();
    if (!mounted) return;
    LocalResourceCatalogRepository.invalidateAfterRestore();
    LocalCharacterRepository.invalidateAfterRestore();
    final nextPersistence = _createChatPersistence();
    final nextAppearance = NyxAppearanceController(
      repository: widget.appearanceRepository,
    );
    final nextBackgrounds = BackgroundImageViewModel(
      widget.backgroundImageRepository,
    );
    final nextCustomStyle = CustomStyleViewModel(
      repository: widget.customStyleRepository,
    );
    final nextOnboarding = _createOnboarding();
    VoidCallback? unregisterNextAppearance;
    VoidCallback? unregisterNextBackground;
    VoidCallback? unregisterNextCustomStyle;
    VoidCallback? unregisterNextPersistence;

    Future<void> discardReplacement() async {
      unregisterNextAppearance?.call();
      unregisterNextBackground?.call();
      unregisterNextCustomStyle?.call();
      unregisterNextPersistence?.call();
      nextOnboarding.dispose();
      nextAppearance.dispose();
      nextBackgrounds.dispose();
      nextCustomStyle.dispose();
      await nextPersistence.close();
    }

    try {
      unregisterNextAppearance = _backupLifecycle.register(nextAppearance);
      unregisterNextBackground = _backupLifecycle.register(nextBackgrounds);
      unregisterNextCustomStyle = _backupLifecycle.register(nextCustomStyle);
      unregisterNextPersistence = _backupLifecycle.register(nextPersistence);
      await Future.wait<void>([
        nextOnboarding.load(),
        nextAppearance.ready,
        nextBackgrounds.ready,
        nextCustomStyle.load(),
      ]);
    } catch (_) {
      await discardReplacement();
      rethrow;
    }
    if (!mounted) {
      await discardReplacement();
      return;
    }
    final oldAppearance = _appearance;
    final oldBackgrounds = _backgroundImages;
    final oldCustomStyle = _customStyle;
    final oldOnboarding = _onboarding;
    _unregisterAppearanceWriter?.call();
    _unregisterBackgroundWriter?.call();
    _unregisterCustomStyleWriter?.call();
    _unregisterChatPersistence?.call();
    _unregisterAppearanceWriter = unregisterNextAppearance;
    _unregisterBackgroundWriter = unregisterNextBackground;
    _unregisterCustomStyleWriter = unregisterNextCustomStyle;
    _unregisterChatPersistence = unregisterNextPersistence;
    setState(() {
      _appearance = nextAppearance;
      _backgroundImages = nextBackgrounds;
      _customStyle = nextCustomStyle;
      _chatPersistence = nextPersistence;
      _onboarding = nextOnboarding;
      _shellEpoch++;
    });
    oldOnboarding.dispose();
    oldAppearance.dispose();
    oldBackgrounds.dispose();
    oldCustomStyle.dispose();
    // 新子树在这一帧注册写入者；等待后才能释放恢复租约。
    await WidgetsBinding.instance.endOfFrame;
  }

  void _closeBackupPage() {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    if (_backupViewModel.restoreCommitted) {
      navigator.popUntil((route) => route.isFirst);
    } else {
      navigator.maybePop();
    }
  }

  @override
  void dispose() {
    _unregisterAppearanceWriter?.call();
    _unregisterBackgroundWriter?.call();
    _unregisterCustomStyleWriter?.call();
    _unregisterChatPersistence?.call();
    _backupViewModel.dispose();
    _onboarding.dispose();
    _appearance.dispose();
    _backgroundImages.dispose();
    _customStyle.dispose();
    unawaited(_chatPersistence.close().catchError((Object _, StackTrace _) {}));
    _kernelDiagnostics.dispose();
    _ownRegex?.close();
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
    // Importing is not selecting. Show the library for an explicit choice.
    final character = await _navigatorKey.currentState
        ?.pushNamed<CharacterCard>(NyxRoutes.characters);
    if (mounted && character != null) {
      await _onboarding.selectCharacter(character);
    }
  });

  Future<void> _configureModelForOnboarding() => _onboarding.runSetup(() async {
    await _navigatorKey.currentState?.pushNamed<void>(NyxRoutes.modelSettings);
    if (mounted) await _onboarding.refreshModel();
  });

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
      characters: _characters,
      catalog: _resources,
      adoptCharacter: CharacterResourceAdopter(_resources).adopt,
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

  Future<SavedCharacter?> _showCharacterImport() async {
    final context = _navigatorKey.currentContext;
    if (context == null) return null;
    final messenger = ScaffoldMessenger.maybeOf(context);
    var worldbookLost = false;
    var regexLost = false;
    final saved = await _showImportSheet<SavedCharacter>(
      CharacterImportSheet(
        pickCard: widget.characterImportFiles.pickCard,
        pickPortrait: widget.characterImportFiles.pickPortrait,
        repository: _characters,
        afterSave: (draft) async {
          final adoption = await CharacterResourceAdopter(_resources)
              .adopt(draft);
          worldbookLost = adoption.worldbookLost;
          regexLost = adoption.regexLost;
        },
      ),
      enableDrag: false,
    );
    if (saved != null && mounted && (messenger?.mounted ?? false)) {
      final outcome = saved.added ? '已导入 ${saved.card.name}' : '角色卡已在角色库中';
      messenger!.showSnackBar(
        SnackBar(
          content: Text(
            worldbookLost || regexLost
                ? '$outcome，${[if (worldbookLost) '世界书', if (regexLost) '正则'].join('、')}未能完整导入'
                : outcome,
          ),
          action: worldbookLost || regexLost
              ? SnackBarAction(
                  label: '重新导入',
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
        barrierLabel: '关闭导入预览',
        constraints: const BoxConstraints(maxWidth: 560),
        sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
        builder: (context) => child,
      );
    } finally {
      _importSheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<NyxAppearance>(
      valueListenable: _appearance,
      child: _NyxHome(
        key: ValueKey(_shellEpoch),
        appearance: _appearance,
        entranceReady: _entranceReady,
        onboarding: _onboarding,
        onImport: _showCharacterImport,
        onOnboardingImport: _importForOnboarding,
        onOnboardingBrowse: _browseForOnboarding,
        onOnboardingModel: _configureModelForOnboarding,
        connections: widget.modelConnectionRepository,
        generation: widget.chatGenerationRepository,
        sessions: _sessions,
        tables: _chatPersistence.tables,
        rules: _chatPersistence.rules,
        cardStorage: _chatPersistence.cardStorage,
        globalVariables: widget.globalVariableRepository,
        history: _history,
        bookmarks: widget.bookmarkRepository,
        transfer: widget.transferRepository,
        transcriptExporter: widget.transcriptExporter,
        characters: _characters,
        resources: _resources,
        regex: _regex,
        personas: widget.personaRepository,
        memory: _memoryRepository,
        plugins: _plugins,
        pluginStates: _pluginStates,
        kernelDiagnostics: _kernelDiagnostics,
        registerBackupWriter: _backupLifecycle.register,
      ),
      builder: (context, appearance, home) => MaterialApp(
        navigatorKey: _navigatorKey,
        builder: (context, child) => CustomStyleScope(
          controller: _customStyle,
          child: BackgroundImageScope(
            controller: _backgroundImages,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        title: 'Nyx',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildNyxTheme(_appearance.tokensFor(Brightness.light)),
        darkTheme: buildNyxTheme(_appearance.tokensFor(Brightness.dark)),
        themeMode: appearance.mode,
        themeAnimationDuration: Duration.zero,
        routes: NyxRoutes.builders(
          appearance: _appearance,
          kernelDiagnostics: _kernelDiagnostics,
          backupViewModel: _backupViewModel,
          onCloseBackup: _closeBackupPage,
          memoryRepository: _memoryRepository,
          registerBackupWriter: _backupLifecycle.register,
          trashRepository: _trashRepository,
          storageStatsRepository: _storageStatsRepository,
          usageStatsRepository: _usageStatsRepository,
          onOpenOnboarding: _reopenOnboarding,
          onImport: _showImportPreview,
          onImportCharacter: _showCharacterImport,
          characterRepository: _characters,
          testCharacterCatalog: widget.testCharacterCatalog,
          personaExchange: widget.personaExchange,
          modelConfigurationExchange: widget.modelConfigurationExchange,
          resourceRepository: _resources,
          resourceExportRepository: _resourceExports,
          resourceBackupService: _resourceBackup,
          pickQuickPhraseImport: widget.pickQuickPhraseImport,
          onImportResource: widget.resourceImportFiles.pick,
          regexMatcher: _regex,
          pluginPackageRepository: _plugins,
          personaRepository: widget.personaRepository,
          modelConnectionRepository: widget.modelConnectionRepository,
          chatGenerationRepository: widget.chatGenerationRepository,
          chatSessionRepository: _sessions,
          onModelConfigurationChanged: _onModelConfigurationChanged,
          onSelectCharacter: (character) =>
              _navigatorKey.currentState?.pop<CharacterCard>(character),
        ),
        home: home,
      ),
    );
  }
}

class _NyxHome extends StatelessWidget {
  const _NyxHome({
    super.key,
    required this.appearance,
    required this.onboarding,
    required this.onImport,
    required this.onOnboardingImport,
    required this.onOnboardingBrowse,
    required this.onOnboardingModel,
    required this.connections,
    required this.generation,
    required this.sessions,
    required this.tables,
    required this.rules,
    required this.cardStorage,
    required this.globalVariables,
    required this.history,
    required this.bookmarks,
    required this.transfer,
    required this.transcriptExporter,
    required this.characters,
    required this.resources,
    required this.regex,
    required this.personas,
    required this.memory,
    required this.plugins,
    required this.pluginStates,
    required this.kernelDiagnostics,
    required this.registerBackupWriter,
    this.entranceReady,
  });

  final NyxAppearanceController appearance;
  final OnboardingViewModel onboarding;
  final Future<void>? entranceReady;
  final VoidCallback onImport;
  final VoidCallback onOnboardingImport;
  final VoidCallback onOnboardingBrowse;
  final VoidCallback onOnboardingModel;
  final ModelConnectionRepository connections;
  final ChatGenerationRepository generation;
  final ChatSessionRepository sessions;
  final TableRepository tables;
  final RuleRepository rules;
  final CardStorageRepository cardStorage;
  final GlobalVariableRepository globalVariables;
  final ChatHistoryRepository history;
  final ChatBookmarkRepository? bookmarks;
  final ChatTransferRepository? transfer;
  final ReadableTranscriptExporter? transcriptExporter;
  final CharacterRepository characters;
  final ResourceCatalogRepository resources;
  final RegexMatcher regex;
  final PersonaRepository personas;
  final MemoryRepository memory;
  final PluginPackageRepository plugins;
  final PluginSessionStateRepository pluginStates;
  final KernelDiagnosticsViewModel kernelDiagnostics;
  final VoidCallback Function(BackupWriterLifecycleOwner owner)
  registerBackupWriter;

  void _go(BuildContext context, String route) {
    Navigator.of(context).pushNamed(route);
  }

  @override
  Widget build(BuildContext context) {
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
                  OnboardingPhase.complete => _buildChat(context),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChat(BuildContext context) => ChatPage(
    initialCharacter: onboarding.selectedCharacter,
    connectionRepository: connections,
    generationRepository: generation,
    sessionRepository: sessions,
    tableRepository: tables,
    ruleRepository: rules,
    cardStorageRepository: cardStorage,
    globalVariableRepository: globalVariables,
    historyRepository: history,
    bookmarkRepository: bookmarks,
    transferRepository: transfer,
    transcriptExporter: transcriptExporter,
    characterRepository: characters,
    resourceRepository: resources,
    regexMatcher: regex,
    personaRepository: personas,
    memoryRepository: memory,
    pluginPackageRepository: plugins,
    pluginStateRepository: pluginStates,
    kernelDiagnostics: kernelDiagnostics,
    registerBackupWriter: registerBackupWriter,
    onOpenCharacters: () =>
        Navigator.of(context).pushNamed<CharacterCard>(NyxRoutes.characters),
    onOpenStudio: () => _go(context, NyxRoutes.studio),
    appearanceDefaults: appearance.value,
    onOpenImport: onImport,
  );
}
