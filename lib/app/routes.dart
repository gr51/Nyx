// 集中定义应用二级路由，并为各功能页面注入导航回调与依赖。

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/app_locale_controller.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/smart_import/data/services/character_import_files.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_catalog.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/trash/data/services/trash_restorer_service.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/appearance/presentation/pages/appearance_hub_page.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/local_assets/presentation/pages/local_assets_page.dart';
import 'package:nyx/features/appearance/presentation/pages/bubble_layout_page.dart';
import 'package:nyx/features/appearance/presentation/pages/canvas_settings_page.dart';
import 'package:nyx/features/appearance/presentation/pages/custom_style_page.dart';
import 'package:nyx/features/appearance/presentation/pages/typography_settings_page.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_worldbook_trial_runner.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_backup_service.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/presentation/pages/resource_backup_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_configuration_exchange_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_tester.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/pages/personas_page.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/appearance/presentation/widgets/theme_token_exchange_sheet.dart';
import 'package:nyx/features/backup/presentation/pages/backup_page.dart';
import 'package:nyx/features/backup/presentation/pages/restore_diagnosis_page.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/image_generation/data/repositories/local_image_generation_config_repository.dart';
import 'package:nyx/features/image_generation/domain/repositories/image_generation_repository.dart';
import 'package:nyx/features/image_generation/presentation/pages/image_generation_settings_page.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';
import 'package:nyx/features/speech_input/presentation/pages/offline_speech_settings_page.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/presentation/pages/storage_management_page.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';
import 'package:nyx/features/settings/presentation/pages/crash_log_page.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/trash/presentation/pages/trash_page.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/pages/usage_stats_page.dart';

import 'theme/nyx_appearance_controller.dart';

/// The app owns all secondary destinations; features expose only callbacks.
abstract final class NyxRoutes {
  static const settings = '/settings';
  static const backup = '/settings/backup';
  static const restoreDiagnosis = '/settings/restore-diagnosis';
  static const crashLogs = '/settings/crash-logs';
  static const trash = '/settings/trash';
  static const storage = '/settings/storage';
  static const usageStats = '/settings/usage-stats';
  static const offlineSpeech = '/settings/offline-speech';
  static const characters = '/characters';
  static const studio = '/studio';
  static const memory = '/memory';
  static const imageGeneration = '/image-generation';
  static const modelSettings = '/model-settings';
  static const appearance = '/appearance';
  static const canvas = '/appearance/canvas';
  static const bubbleLayout = '/appearance/bubble-layout';
  static const typography = '/appearance/typography';
  static const customStyle = '/appearance/custom-style';
  static const lorebooks = '/lorebooks';
  static const presets = '/presets';
  static const regex = '/regex';
  static const plugins = '/plugins';
  static const quickPhrases = '/quick-phrases';
  static const personas = '/personas';
  static const localAssets = '/local-assets';
  static const resourceBackup = '/resource-backup';

  static Map<String, WidgetBuilder> builders({
    required NyxAppearanceController appearance,
    AppLocaleController? localeController,
    required VoidCallback onImport,
    required Future<SavedCharacter?> Function() onImportCharacter,
    required ValueChanged<CharacterCard> onSelectCharacter,
    CharacterRepository? characterRepository,
    ReadOnlyCharacterCatalog? testCharacterCatalog,
    PersonaExchangeRepository? personaExchange,
    ModelConfigurationExchangeRepository? modelConfigurationExchange,
    required ResourceCatalogRepository resourceRepository,
    ResourceExportRepository? resourceExportRepository,
    ResourceBackupService? resourceBackupService,
    Future<QuickPhraseImportPreview?> Function()? pickQuickPhraseImport,
    Future<List<CatalogResource>> Function(ResourceKind kind)? onImportResource,
    Future<ResourceImportPreview> Function(ResourceKind kind)?
    onImportResourceWithLease,
    RegexMatcher? regexMatcher,
    required PluginInstallationRepository pluginPackageRepository,
    required PersonaRepository personaRepository,
    required ModelConnectionRepository modelConnectionRepository,
    ModelConnectionTester? modelConnectionTester,
    ChatGenerationRepository? chatGenerationRepository,
    ChatSessionRepository chatSessionRepository =
        const LocalChatSessionRepository(),
    ValueChanged<ModelConfiguration>? onModelConfigurationChanged,
    VoidCallback? onOpenBackup,
    BackupViewModel? backupViewModel,
    VoidCallback? onCloseBackup,
    MemoryRepository? memoryRepository,
    ImageGenerationConfigRepository? imageGenerationConfigRepository,
    VoidCallback Function(BackupWriterLifecycleOwner owner)?
    registerBackupWriter,
    TrashRepository? trashRepository,
    StorageStatsRepository? storageStatsRepository,
    UsageStatsRepository? usageStatsRepository,
    VoidCallback? onOpenOnboarding,
    Future<Uint8List?> Function()? pickCharacterPortrait,
    Future<Uint8List?> Function()? pickCharacterExpression,
  }) {
    Widget page(Widget child) => child;
    final resources = resourceRepository;
    final trashRestorer = TrashRestorerService(
      characters: characterRepository ?? const LocalCharacterRepository(),
      sessions: chatSessionRepository,
      resources: resources,
    );
    Future<bool> restoreTrashItem(TrashItem item) async {
      final restored = await trashRestorer.restore(item);
      if (restored && item.category == TrashItemCategory.session) {
        ChatSessionCatalog.markRestored(
          chatSessionRepository,
          sessionId: item.originalId,
        );
      }
      return restored;
    }

    Future<List<CatalogResource>> Function()? importOf(ResourceKind kind) =>
        onImportResource == null ? null : () => onImportResource(kind);
    Future<ResourceImportPreview> Function()? importWithLeaseOf(
      ResourceKind kind,
    ) => onImportResourceWithLease == null
        ? null
        : () => onImportResourceWithLease(kind);

    return {
      settings: (context) => ListenableBuilder(
        listenable: Listenable.merge([
          appearance,
          appearance.failure,
          ?localeController,
        ]),
        builder: (context, child) => SettingsPage(
          themeMode: appearance.value.mode,
          onThemeModeChanged: appearance.setMode,
          language: localeController?.value ?? defaultAppLanguage,
          onLanguageChanged: localeController == null
              ? null
              : (lang) => localeController.setLanguage(lang),
          saveFailed: appearance.failure.value != null,
          onRetrySave: appearance.retrySave,
          onOpenBackup:
              onOpenBackup ??
              (backupViewModel == null
                  ? null
                  : () => Navigator.of(context).pushNamed(backup)),
          onOpenTrash: trashRepository == null
              ? null
              : () => Navigator.of(context).pushNamed(trash),
          onOpenStorage: storageStatsRepository == null
              ? null
              : () => Navigator.of(context).pushNamed(storage),
          onOpenUsageStats: usageStatsRepository == null
              ? null
              : () => Navigator.of(context).pushNamed(usageStats),
          onOpenOfflineSpeech: () =>
              Navigator.of(context).pushNamed(offlineSpeech),
          onOpenOnboarding: onOpenOnboarding,
          sendKey: appearance.sendKey,
          onSendKeyChanged: appearance.setSendKey,
          immersiveMode: appearance.immersiveMode,
          onImmersiveModeChanged: appearance.setImmersiveMode,
          confirmBeforeSend: appearance.confirmBeforeSend,
          onConfirmBeforeSendChanged: appearance.setConfirmBeforeSend,
          confirmBeforeRegenerate: appearance.confirmBeforeRegenerate,
          onConfirmBeforeRegenerateChanged:
              appearance.setConfirmBeforeRegenerate,
          confirmBeforeDelete: appearance.confirmBeforeDelete,
          onConfirmBeforeDeleteChanged: appearance.setConfirmBeforeDelete,
          smoothPriority: appearance.smoothPriority,
          onSmoothPriorityChanged: appearance.setSmoothPriority,
          characterExpressions: appearance.characterExpressions,
          onCharacterExpressionsChanged: appearance.setCharacterExpressions,
        ),
      ),
      if (backupViewModel != null)
        backup: (context) =>
            BackupPage(model: backupViewModel, onClose: onCloseBackup),
      if (backupViewModel != null)
        restoreDiagnosis: (context) =>
            RestoreDiagnosisPage(backup: backupViewModel),
      crashLogs: (context) => const CrashLogPage(),
      if (trashRepository != null)
        trash: (context) => TrashPage(
          repository: trashRepository,
          onRestoreItem: restoreTrashItem,
        ),
      if (storageStatsRepository != null)
        storage: (context) =>
            StorageManagementPage(repository: storageStatsRepository),
      if (usageStatsRepository != null)
        usageStats: (context) =>
            UsageStatsPage(repository: usageStatsRepository),
      offlineSpeech: (context) => const OfflineSpeechSettingsPage(),
      if (memoryRepository != null)
        memory: (context) => MemorySettingsPage(
          repository: memoryRepository,
          registerBackupWriter: registerBackupWriter,
        ),
      imageGeneration: (context) => ImageGenerationSettingsPage(
        configRepository:
            imageGenerationConfigRepository ??
            LocalImageGenerationConfigRepository(),
        modelRepository: modelConnectionRepository,
      ),
      characters: (context) => LibraryPage(
        onImport: onImportCharacter,
        repository: characterRepository,
        testCatalog: testCharacterCatalog,
        pickPortrait: pickCharacterPortrait,
        pickExpression:
            pickCharacterExpression ??
            const CharacterImportFiles().pickExpression,
        hasConversation: (id) async => (await chatSessionRepository.loadAll())
            .sessions
            .any((session) => session.character.id == id),
        onSelect: onSelectCharacter,
        onOpenSettings: () => Navigator.of(context).pushNamed(settings),
      ),
      studio: (context) => StudioPage(
        onImport: onImport,
        onOpenModelSettings: () =>
            Navigator.of(context).pushNamed(modelSettings),
        onOpenLorebooks: () => Navigator.of(context).pushNamed(lorebooks),
        onOpenPresets: () => Navigator.of(context).pushNamed(presets),
        onOpenRegex: () => Navigator.of(context).pushNamed(regex),
        onOpenPlugins: () => Navigator.of(context).pushNamed(plugins),
        onOpenQuickPhrases: () => Navigator.of(context).pushNamed(quickPhrases),
        onOpenPersonas: () => Navigator.of(context).pushNamed(personas),
        onOpenAppearance: () =>
            Navigator.of(context).pushNamed(NyxRoutes.appearance),
        onOpenMemory: memoryRepository == null
            ? null
            : () => Navigator.of(context).pushNamed(memory),
        onOpenImageGeneration: () =>
            Navigator.of(context).pushNamed(imageGeneration),
        onOpenResourceBackup: resourceBackupService == null
            ? null
            : () => Navigator.of(context).pushNamed(resourceBackup),
        onOpenSettings: () => Navigator.of(context).pushNamed(settings),
        modelRepository: modelConnectionRepository,
        personaRepository: personaRepository,
        resourceRepository: resources,
        pluginRepository: pluginPackageRepository,
      ),
      modelSettings: (context) => ModelSettingsPage(
        repository: modelConnectionRepository,
        exchange: modelConfigurationExchange,
        connectionTester: modelConnectionTester,
        onChanged: onModelConfigurationChanged,
      ),
      NyxRoutes.appearance: (context) => ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => AppearanceHubPage(
          themeMode: appearance.value.mode,
          onThemeModeChanged: appearance.setMode,
          onSelectTheme: (preset) => appearance.selectPreset(
            preset,
            MediaQuery.platformBrightnessOf(context),
          ),
          onOpenCanvas: () => Navigator.of(context).pushNamed(canvas),
          onOpenBubbleLayout: () =>
              Navigator.of(context).pushNamed(bubbleLayout),
          onOpenTypography: () => Navigator.of(context).pushNamed(typography),
          onOpenCustomStyle: () => Navigator.of(context).pushNamed(customStyle),
        onOpenLocalAssets: () => Navigator.of(context).pushNamed(localAssets),
          onOpenTokenExchange: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) {
              final settings = appearance.settings;
              return ThemeTokenExchangeSheet(
                currentDefaults: settings.defaults,
                composer: settings.composer,
                onApplyTokens: appearance.applyThemeTokens,
              );
            },
          ),
        ),
      ),
      canvas: (context) => ListenableBuilder(
        listenable: Listenable.merge([appearance, appearance.failure]),
        builder: (context, child) => CanvasSettingsPage(
          onBackgroundChanged: appearance.setBackground,
          onDimChanged: appearance.setBackgroundDim,
          onBlurChanged: appearance.setBackgroundBlur,
          error: appearance.failure.value == null
              ? null
              : NyxStrings.tr(
                  context,
                  '外观设置未能保存，请重试',
                  'Could not save appearance settings. Please try again.',
                ),
          onRetry: appearance.retrySave,
        ),
      ),
      bubbleLayout: (context) => BubbleLayoutPage(appearance: appearance),
      typography: (context) => ListenableBuilder(
        listenable: Listenable.merge([appearance, appearance.failure]),
        builder: (context, child) => TypographySettingsPage(
          onReadingSizeChanged: appearance.setReadingSize,
          onLineHeightChanged: appearance.setLineHeight,
          onReadingFontChanged: appearance.setReadingFont,
          onResetLineHeight: appearance.resetLineHeight,
          error: appearance.failure.value == null
              ? null
              : NyxStrings.tr(
                  context,
                  '外观设置未能保存，请重试',
                  'Could not save appearance settings. Please try again.',
                ),
          onRetry: appearance.retrySave,
        ),
      ),
      customStyle: (context) => page(const CustomStylePage()),
      lorebooks: (context) => WorkshopResourcesPage(
        kind: ResourceKind.worldbook,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.worldbook),
        onImportWithLease: importWithLeaseOf(ResourceKind.worldbook),
        createWorldbookTrialRunner: () => IsolateWorldbookTrialRunner(),
      ),
      presets: (context) => WorkshopResourcesPage(
        kind: ResourceKind.preset,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.preset),
        onImportWithLease: importWithLeaseOf(ResourceKind.preset),
      ),
      regex: (context) => WorkshopResourcesPage(
        kind: ResourceKind.regex,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.regex),
        onImportWithLease: importWithLeaseOf(ResourceKind.regex),
        regexMatcher: regexMatcher,
      ),
      plugins: (context) => PluginsPage(repository: pluginPackageRepository),
      quickPhrases: (context) => WorkshopResourcesPage(
        kind: ResourceKind.quickPhrase,
        pickQuickPhraseImport: pickQuickPhraseImport,
        repository: resources,
        exportRepository: resourceExportRepository,
      ),
      personas: (context) => PersonasPage(
        repository: personaRepository,
        exchange: personaExchange,
      ),
      localAssets: (context) => LocalAssetsPage(onImport: onImport),
      if (resourceBackupService != null)
        resourceBackup: (context) =>
            ResourceBackupPage(service: resourceBackupService),
    };
  }
}
