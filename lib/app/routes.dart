// 集中定义应用二级路由，并为各功能页面注入导航回调与依赖。
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/appearance/presentation/pages/appearance_hub_page.dart';
import 'package:nyx/features/appearance/presentation/pages/bubble_layout_page.dart';
import 'package:nyx/features/appearance/presentation/pages/canvas_settings_page.dart';
import 'package:nyx/features/appearance/presentation/pages/custom_style_page.dart';
import 'package:nyx/features/appearance/presentation/pages/typography_settings_page.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_configuration_exchange_repository.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/local_assets/presentation/pages/local_assets_page.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_worldbook_trial_runner.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_backup_service.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/presentation/pages/resource_backup_page.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/pages/personas_page.dart';
import 'package:nyx/features/tavern_kernel/presentation/pages/kernel_diagnosis_page.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/tavern_kernel/presentation/view_models/kernel_diagnostics_view_model.dart';
import 'package:nyx/features/appearance/presentation/widgets/theme_token_exchange_sheet.dart';
import 'package:nyx/features/backup/presentation/pages/backup_page.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/presentation/pages/storage_management_page.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/trash/presentation/pages/trash_page.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/pages/usage_stats_page.dart';

import 'theme/nyx_appearance_controller.dart';

/// The app owns all secondary destinations; features expose only callbacks.
abstract final class NyxRoutes {
  static const settings = '/settings';
  static const backup = '/settings/backup';
  static const trash = '/settings/trash';
  static const storage = '/settings/storage';
  static const usageStats = '/settings/usage-stats';
  static const kernelDiagnosis = '/settings/kernel-diagnosis';
  static const characters = '/characters';
  static const studio = '/studio';
  static const memory = '/memory';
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
    RegexMatcher? regexMatcher,
    required PluginPackageRepository pluginPackageRepository,
    required PersonaRepository personaRepository,
    required ModelConnectionRepository modelConnectionRepository,
    ChatGenerationRepository? chatGenerationRepository,
    ChatSessionRepository chatSessionRepository =
        const LocalChatSessionRepository(),
    ValueChanged<ModelConfiguration>? onModelConfigurationChanged,
    KernelDiagnosticsViewModel? kernelDiagnostics,
    VoidCallback? onOpenBackup,
    BackupViewModel? backupViewModel,
    VoidCallback? onCloseBackup,
    MemoryRepository? memoryRepository,
    TrashRepository? trashRepository,
    StorageStatsRepository? storageStatsRepository,
    UsageStatsRepository? usageStatsRepository,
    VoidCallback? onOpenOnboarding,
  }) {
    Widget page(Widget child) => child;
    final resources = resourceRepository;
    final trashRestorer = _TrashRestorer(
      characters: characterRepository ?? const LocalCharacterRepository(),
      sessions: chatSessionRepository,
      resources: resources,
    );

    Future<List<CatalogResource>> Function()? importOf(ResourceKind kind) =>
        onImportResource == null ? null : () => onImportResource(kind);

    return {
      settings: (context) => ListenableBuilder(
        listenable: Listenable.merge([appearance, appearance.failure]),
        builder: (context, child) => SettingsPage(
          themeMode: appearance.value.mode,
          onThemeModeChanged: appearance.setMode,
          saveFailed: appearance.failure.value != null,
          onRetrySave: appearance.retrySave,
          onOpenKernelDiagnosis: () =>
              Navigator.of(context).pushNamed(kernelDiagnosis),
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
          onOpenOnboarding: onOpenOnboarding,
        ),
      ),
      if (backupViewModel != null)
        backup: (context) =>
            BackupPage(model: backupViewModel, onClose: onCloseBackup),
      if (trashRepository != null)
        trash: (context) => TrashPage(
          repository: trashRepository,
          onRestoreItem: trashRestorer.restore,
        ),
      if (storageStatsRepository != null)
        storage: (context) =>
            StorageManagementPage(repository: storageStatsRepository),
      if (usageStatsRepository != null)
        usageStats: (context) =>
            UsageStatsPage(repository: usageStatsRepository),
      if (memoryRepository != null)
        memory: (context) => MemorySettingsPage(repository: memoryRepository),
      kernelDiagnosis: (context) =>
          KernelDiagnosisPage(model: kernelDiagnostics),
      characters: (context) => LibraryPage(
        onImport: onImportCharacter,
        repository: characterRepository,
        testCatalog: testCharacterCatalog,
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
        onOpenResourceBackup: resourceBackupService == null
            ? null
            : () => Navigator.of(context).pushNamed(resourceBackup),
      ),
      modelSettings: (context) => ModelSettingsPage(
        repository: modelConnectionRepository,
        exchange: modelConfigurationExchange,
        onChanged: onModelConfigurationChanged,
      ),
      NyxRoutes.appearance: (context) => AppearanceHubPage(
        onSelectTheme: (preset) => appearance.selectPreset(
          preset,
          MediaQuery.platformBrightnessOf(context),
        ),
        onOpenCanvas: () => Navigator.of(context).pushNamed(canvas),
        onOpenBubbleLayout: () => Navigator.of(context).pushNamed(bubbleLayout),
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
      canvas: (context) => ListenableBuilder(
        listenable: Listenable.merge([appearance, appearance.failure]),
        builder: (context, child) => CanvasSettingsPage(
          onBackgroundChanged: appearance.setBackground,
          onDimChanged: appearance.setBackgroundDim,
          onBlurChanged: appearance.setBackgroundBlur,
          error: appearance.failure.value == null ? null : '外观设置未能保存，请重试',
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
          error: appearance.failure.value == null ? null : '外观设置未能保存，请重试',
          onRetry: appearance.retrySave,
        ),
      ),
      customStyle: (context) => page(const CustomStylePage()),
      lorebooks: (context) => WorkshopResourcesPage(
        kind: ResourceKind.worldbook,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.worldbook),
        createWorldbookTrialRunner: () => IsolateWorldbookTrialRunner(),
      ),
      presets: (context) => WorkshopResourcesPage(
        kind: ResourceKind.preset,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.preset),
      ),
      regex: (context) => WorkshopResourcesPage(
        kind: ResourceKind.regex,
        repository: resources,
        exportRepository: resourceExportRepository,
        onImport: importOf(ResourceKind.regex),
        regexMatcher: regexMatcher,
      ),
      plugins: (context) => PluginsPage(
        repository: pluginPackageRepository,
      ),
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

// 快照沿用各仓储的 JSON 格式；只恢复单条资源，不替换目录或默认配置。
final class _TrashRestorer {
  const _TrashRestorer({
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
        final loaded = await sessions.loadAll();
        for (final current in loaded.sessions) {
          if (current.id == item.originalId) {
            return _sameJson(
              ChatSessionMapper.encode(current),
              ChatSessionMapper.encode(snapshot),
            );
          }
        }
        // 无法排除同 ID 损坏记录时，不冒险覆盖现存文档。
        if (loaded.hasUnreadableRecords) return false;
        await sessions.save(snapshot);
        final saved = await sessions.loadAll();
        return saved.sessions.any(
          (current) => current.id == item.originalId &&
              _sameJson(
                ChatSessionMapper.encode(current),
                ChatSessionMapper.encode(snapshot),
              ),
        );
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
      a.hasEmbeddedScripts == b.hasEmbeddedScripts;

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
