// 组装聊天与会话侧栏，将真实消息、离线卡片和临时推理投影接入界面。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, listEquals;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/image_generation/data/repositories/local_image_generation_config_repository.dart';
import 'package:nyx/features/image_generation/data/repositories/local_session_visual_repository.dart';
import 'package:nyx/features/image_generation/data/services/http_image_generation_adapter.dart';
import 'package:nyx/features/image_generation/domain/models/session_visual_cast.dart';
import 'package:nyx/features/image_generation/domain/services/image_generation_scheduler.dart';
import 'package:nyx/features/image_generation/domain/services/visual_cast_extractor.dart';
import 'package:nyx/features/image_generation/presentation/widgets/image_generation_scope.dart';
import 'package:nyx/features/image_generation/presentation/widgets/session_visual_studio_sheet.dart';
import 'package:nyx/features/personas/data/services/persona_avatar_store.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/public/nyx_plugin_public.dart'
    show NyxPluginConversationScopePorts;
import 'package:nyx/features/plugins/domain/services/plugin_network_transport.dart';
import 'package:nyx/features/plugins/presentation/services/flutter_plugin_interaction_service.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/rules/presentation/pages/rules_page.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';

import 'package:nyx/features/plugins/host/chat_native_plugin_host.dart';

import '../services/chat_card_session_adapter.dart';
import '../services/chat_sandbox_document_source.dart';
import '../services/chat_page_actions.dart';
import '../services/chat_sdk_card_surface_runtime.dart';
import '../services/chat_session_contribution.dart';

import '../widgets/chat_default_plugin_picker.dart';
import '../widgets/chat_page_composer_panels.dart';
import '../widgets/chat_page_drawers.dart';
import '../widgets/chat_page_header_section.dart';

import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_plugin_grant.dart';
import 'chat_group_settings_page.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session.dart';

import '../../domain/repositories/global_variable_repository.dart';
import '../view_models/chat_variable_view.dart';
import '../services/chat_message_actions.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/repositories/chat_history_repository.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/repositories/chat_bookmark_repository.dart';
import '../view_models/chat_bookmarks_view_model.dart';
import '../view_models/chat_card_assets.dart';
import '../view_models/chat_message_edit.dart';
import '../view_models/chat_message_target.dart';
import '../widgets/chat_bookmarks_sheet.dart';
import '../view_models/chat_history_view_model.dart';
import '../../domain/repositories/chat_transfer_repository.dart';
import '../../domain/repositories/readable_transcript_exporter.dart';
import '../view_models/chat_transfer_view_model.dart';
import '../services/chat_message_presenter.dart';
import '../services/chat_quick_phrase_draft_actions.dart';
import '../services/chat_session_settings_routes.dart';
import '../view_models/chat_display_projection.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_model_selection_view_model.dart';
import '../view_models/chat_plugin_execution_controller.dart';
import '../view_models/chat_conversation_state_view_model.dart';
import '../widgets/chat_appearance_scope.dart';
import '../view_models/chat_view_model.dart';
import '../view_models/chat_input_state.dart';
import '../view_models/chat_providers.dart';
import '../widgets/chat_action_sheet.dart';
import '../widgets/chat_batch_action_bar.dart';
import '../widgets/chat_compatibility_surface.dart';
import '../widgets/chat_conversation.dart';
import '../widgets/chat_preferences_scope.dart';
import '../widgets/chat_dialogue_message.dart';
import '../widgets/chat_empty_state.dart';
import '../widgets/chat_greeting_picker.dart';
import '../widgets/chat_message_editor.dart';
import '../widgets/chat_session_status.dart';
import '../widgets/chat_prompt_preview_sheet.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/repositories/chat_image_repository.dart';
import '../../data/repositories/local_chat_image_repository.dart';

import 'package:nyx/core/platform/local_document_port.dart';
import 'package:nyx/core/platform/android_local_document_adapter.dart';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

part 'chat_page_batch_actions.dart';
part 'chat_page_sheets.dart';
part 'chat_page_plugin_host.dart';
part 'chat_page_composer_actions.dart';

/// 当前会话变量 owner 提供的快照和消息显示 key 对应的真实 swipe 地址。
/// 尚未绑定当前会话时返回 null；变量变更由宿主触发页面重建。
typedef ReadChatCompatibilityVariables = ChatCompatibilityVariables? Function(
  ChatSession session,
);

/// Chat presentation and overlays; the app owns all destination navigation.
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    this.onOpenHistory,
    this.onOpenSessionContext,
    required this.onOpenCharacters,
    required this.onOpenStudio,
    this.onOpenAppearance,
    this.onOpenModelSettings,
    this.onOpenPresets,
    this.onOpenPlugins,
    this.onOpenQuickPhrases,
    this.onOpenLorebooks,
    this.onOpenRegex,
    this.appearanceDefaults,
    this.onOpenComposerActions,
    this.pickImageFile,
    this.imageRepository = const LocalChatImageRepository(),
    required this.onOpenImport,
    this.onSelectTheme,
    this.onLayoutChanged,
    this.onReadingSizeChanged,
    this.title = '对话',
    this.characterName,
    this.initialCharacter,
    this.messages = const [],
    this.draftController,
    this.stageBackground,
    this.stageSprite,
    this.onSend,
    this.onSearchQueryChanged,
    this.connectionRepository,
    this.generationRepository,
    this.sessionRepository,
    this.tableRepository,
    this.ruleRepository,
    this.cardStorageRepository,
    this.globalVariableRepository,
    this.characterRepository,
    this.historyRepository,
    this.bookmarkRepository,
    this.transferRepository,
    this.transcriptExporter,
    this.resourceRepository,
    this.regexMatcher,
    this.readCompatibilityVariables,
    this.personaRepository,
    this.memoryRepository,
    this.memoryVectors,
    this.pluginPackageRepository,
    this.pluginStateRepository,
    this.pluginNetworkTransport,
    this.nativePlugins,
    this.conversationScopeOwnerFactory,
    this.sessionContributionFactory,
    this.registerBackupWriter,
    this.tokenizerProvider = const UnsupportedChatWorldbookTokenizerProvider(),
  }) : assert((connectionRepository == null) == (generationRepository == null)),
       assert((connectionRepository == null) == (sessionRepository == null)),
       assert(
         connectionRepository == null ||
             (messages.length == 0 &&
                 onSend == null &&
                 draftController == null),
       );

  /// Optional presentation observers; the page owns opening its own drawers.
  final VoidCallback? onOpenHistory;
  final VoidCallback? onOpenSessionContext;
  final Future<CharacterCard?> Function() onOpenCharacters;
  final VoidCallback onOpenStudio;
  final VoidCallback? onOpenAppearance;
  final VoidCallback? onOpenModelSettings;
  final VoidCallback? onOpenPresets;
  final VoidCallback? onOpenPlugins;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback? onOpenLorebooks;
  final VoidCallback? onOpenRegex;
  final NyxAppearance? appearanceDefaults;
  final VoidCallback? onOpenComposerActions;
  final PickLocalFile? pickImageFile;
  final ChatImageRepository imageRepository;
  final VoidCallback onOpenImport;
  final ValueChanged<NyxTheme>? onSelectTheme;
  final ValueChanged<NyxLayoutMode>? onLayoutChanged;
  final ValueChanged<double>? onReadingSizeChanged;
  final String title;
  final String? characterName;
  final CharacterCard? initialCharacter;

  /// Legacy presentation fixtures; never used as generation history.
  final List<Widget> messages;
  final TextEditingController? draftController;
  final ImageProvider? stageBackground;
  final ImageProvider? stageSprite;
  final ValueChanged<String>? onSend;
  final ValueChanged<String>? onSearchQueryChanged;

  /// Real chat requires all three repositories; fixtures require none.
  final ModelConnectionRepository? connectionRepository;
  final ChatGenerationRepository? generationRepository;
  final ChatSessionRepository? sessionRepository;
  final TableRepository? tableRepository;
  final RuleRepository? ruleRepository;
  final CardStorageRepository? cardStorageRepository;
  final GlobalVariableRepository? globalVariableRepository;
  final CharacterRepository? characterRepository;
  final ChatHistoryRepository? historyRepository;
  final ChatBookmarkRepository? bookmarkRepository;
  final ChatTransferRepository? transferRepository;
  final ReadableTranscriptExporter? transcriptExporter;
  final ResourceCatalogRepository? resourceRepository;
  final RegexMatcher? regexMatcher;
  final ReadChatCompatibilityVariables? readCompatibilityVariables;

  /// Null leaves every conversation without a persona.
  final PersonaRepository? personaRepository;
  final MemoryRepository? memoryRepository;
  final MemoryVectorIndexer? memoryVectors;
  final PluginPackageRepository? pluginPackageRepository;
  final PluginSessionStateRepository? pluginStateRepository;
  final PluginNetworkTransport? pluginNetworkTransport;

  /// 由应用所有者按会话提供已授权的原生入口；返回稳定的注册对象。
  final List<ChatNativePluginRegistration> Function(String sessionId)?
  nativePlugins;

  /// 应用通过公开资源端口为每个宿主装配独立变量 owner，不在聊天层解释兼容正文。
  final NyxPluginConversationScopePorts Function(ChatNativePluginHost host)?
  conversationScopeOwnerFactory;

  /// 应用选择会话功能所有者，页面只协调它的生命周期及通用投影。
  final ChatSessionContributionFactory? sessionContributionFactory;

  final VoidCallback Function(BackupWriterLifecycleOwner owner)?
  registerBackupWriter;
  final ChatWorldbookTokenizerProvider tokenizerProvider;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _cardSurfacesKey = GlobalKey<ChatCompatibilitySurfacePoolState>();
  final _conversationKey = GlobalKey();
  final _historyKey = GlobalKey();
  final _sessionDrawerKey = GlobalKey();
  final _draft = TextEditingController();
  final _draftFocus = FocusNode();

  /// 预设 id 到名称，用于会话侧栏显示当前预设。
  Map<String, String> _presetNames = const {};
  StreamSubscription<void>? _presetChanges;
  ChatNativePluginHost? _nativePluginHost;
  bool _rebuildingNativePluginHost = false;
  String? _lastSyncedSessionId;
  bool _lastSyncedReady = false;
  String? _lastSurfaceDebugPayload;
  Future<void> _nativePluginRehostDebugWrites = Future<void>.value();
  BuildContext? _interactionContext;
  late final _pluginInteractions = FlutterPluginInteractionService(
    context: () => _interactionContext ?? context,
    isCurrent: () => mounted && _ready,
  );
  ChatSessionContribution? _sessionContribution;
  ChatPluginExecutionController? _pluginExecutionController;
  final _sdkCardSurfaceRuntime = ChatSdkCardSurfaceRuntime();
  ProviderContainer? _chatScope;
  ProviderSubscription<ChatInputState>? _inputSubscription;
  ProviderSubscription<ChatDisplayState>? _displaySubscription;
  ProviderSubscription<String?>? _titleSubscription;
  ProviderSubscription<ChatDisplayProjectionState>? _projectionSubscription;
  ChatConversationStateViewModel? _conversationState;
  ValueNotifier<ChatInputState>? _inputState;
  ValueNotifier<ChatDisplayState>? _displayState;
  String? _sessionTitle;
  ChatViewModel? _model;
  ChatCardSessionAdapter? _cardSessionHost;
  StreamSubscription<int>? _nativeRuntimeChanges;
  String? _missingCardRuntime;
  VoidCallback? _unregisterBackupWriter;
  ChatHistoryViewModel? _history;
  ChatBookmarksViewModel? _bookmarks;
  ChatTransferViewModel? _transfer;
  ChatModelSelectionViewModel? _modelChoices;
  ChatDisplayText? _display;
  ChatDisplayProjection? _displayProjection;
  CharacterCard? _fixtureCharacter;
  bool _syncingDraft = false;
  bool _searchOpen = false;
  bool _promptPreviewOpen = false;
  bool _batchSelecting = false;
  bool _batchBusy = false;
  String? _batchSessionId;
  final Set<String> _batchSelectedKeys = <String>{};

  bool _pickingImage = false;
  late final ImageGenerationScheduler _imageScheduler;
  int _lastObservedAutoSummarySerial = 0;
  int _lastObservedCompactionSerial = 0;
  bool _backgroundCastSyncRunning = false;
  bool _wasModelBusy = false;
  final Set<String> _autoImageTriggeredKeys = <String>{};
  Timer? _pluginGateTimer;
  String? _pluginGateSessionId;
  bool _pluginGateTimedOut = false;

  void _setState(VoidCallback fn) => setState(fn);

  bool _historyVisible = false;
  bool _sessionDrawerVisible = false;
  bool _drawerNavigating = false;
  int _drawerNavigationRevision = 0;
  bool _routeCurrent = true;

  bool get _drawerActive =>
      _historyVisible || _sessionDrawerVisible || _drawerNavigating;

  CharacterCard? get _character => _model?.character ?? _fixtureCharacter;
  bool _perfReadyLogged = false;
  bool _perfBuildLogged = false;

  bool get _ready =>
      !(_model?.loading ?? false) && !(_model?.loadFailed ?? false);

  @override
  void initState() {
    super.initState();
    nyxPerfTrace('chatPage.initState');
    _imageScheduler = ImageGenerationScheduler(
      configRepository: LocalImageGenerationConfigRepository(),
      visualRepository: LocalSessionVisualRepository(),
      adapter: HttpImageGenerationAdapter(),
      extractor:
          widget.connectionRepository != null &&
              widget.generationRepository != null
          ? VisualCastExtractor(
              connections: widget.connectionRepository!,
              generation: widget.generationRepository!,
              tokenizerProvider: widget.tokenizerProvider,
            )
          : null,
    );
    WidgetsBinding.instance.addObserver(this);
    if (kDebugMode) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_maybeDebugNewSession()),
      );
    }
    if (widget.resourceRepository case final resources?) {
      _presetChanges = resources.changes.listen((_) => _loadPresetNames());
      _loadPresetNames();
    }
    if (widget.connectionRepository != null) {
      _chatScope = ProviderContainer();
      ChatViewModel create() => ChatViewModel(
        connections: widget.connectionRepository!,
        generation: widget.generationRepository!,
        sessions: widget.sessionRepository!,
        pluginPackages: widget.pluginPackageRepository,
        selectDefaultPlugins: (installations) async {
          if (!mounted) return null;
          return showDialog<List<ChatPluginGrant>>(
            context: context,
            builder: (_) =>
                ChatDefaultPluginPicker(installations: installations),
          );
        },
        characters: widget.characterRepository,
        resources: widget.resourceRepository,
        regexMatcher: widget.regexMatcher,
        personas: widget.personaRepository,
        memory: widget.memoryRepository,
        memoryVectors: widget.memoryVectors,
        tables: widget.tableRepository,
        rules: widget.ruleRepository,
        tokenizerProvider: widget.tokenizerProvider,
        nativeCardRules: (session) async =>
            await _sessionContribution?.readRules(session),
        nativeCardPreferences: (session) async =>
            await _sessionContribution?.readPreferences(session),
        authorizeNativeCardRules: (session, pack) async =>
            await _sessionContribution?.authorizeRules(session, pack) ?? false,
        globalVariables: widget.globalVariableRepository,
        initialCharacter: widget.initialCharacter,
        nativePluginPrompts: () =>
            _nativePluginHost?.activePromptContributions() ?? const [],
        beginNativePluginTurn: (turn, isCurrent) =>
            _nativePluginHost?.beginPromptTurn(
              turn,
              isRequestCurrent: isCurrent,
            ) ??
            () {},
        // 卡片脚本注入与原生插件注入共用同一入口；端口按当前会话与授权实时投影。
        nativePluginInjections: () => [
          ...?_nativePluginHost?.activePromptInjections(),
          ...?_cardSessionPort()?.promptInjections(),
        ],
        consumeNativePluginEphemeral: (used) {
          _nativePluginHost?.consumeEphemeralPrompts(used);
          _cardSessionPort()?.consumePromptInjections(used);
        },
        nativePluginVariables: () =>
            _nativePluginHost?.activeVariables() ?? const {},
        cardRuntimeHandlesWorldbooks: () =>
            _nativePluginHost?.cardRuntimeHandlesWorldbooks ?? false,
        cardRuntimeHandlesRegex: () =>
            _nativePluginHost?.cardRuntimeHandlesRegex ?? false,
        cardRuntimeTextRewriter: () =>
            _nativePluginHost?.cardRuntimeTextRewriter,
        debugActivePlugins: () =>
            _nativePluginHost?.debugActivePluginIds ?? const [],
      );
      _model = _chatScope!.read(chatViewModelProvider(create));
      _lastObservedAutoSummarySerial = _model!.autoSummary.savedSerial;
      _lastObservedCompactionSerial = _model!.compaction.compactedSerial;
      _model!.autoSummary.addListener(_onAutoSummaryChanged);
      _model!.compaction.addListener(_onCompactionChanged);
      _createSessionContribution();
      _syncPluginExecutionController();
      _cardSessionHost = ChatCardSessionAdapter(_model!);
      _inputSubscription = _chatScope!.listen(chatInputStateProvider(create), (
        previous,
        next,
      ) {
        final state = _inputState;
        if (state == null) {
          _inputState = ValueNotifier(next);
        } else {
          state.value = next;
        }
        _syncDraft();
      }, fireImmediately: true);
      _titleSubscription = _chatScope!.listen(
        chatSessionTitleProvider(create),
        (previous, next) {
          _sessionTitle = next;
          if (previous != next && mounted) setState(() {});
        },
        fireImmediately: true,
      );
      _displaySubscription = _chatScope!.listen(
        chatDisplayStateProvider(create),
        (previous, next) {
          final state = _displayState;
          if (state == null) {
            _displayState = ValueNotifier(next);
          } else {
            state.value = next;
          }
        },
        fireImmediately: true,
      );
      _model!.addListener(_onModelChanged);
      _unregisterBackupWriter = widget.registerBackupWriter?.call(_model!);
      _display = ChatDisplayText(
        resources: widget.resourceRepository,
        matcher: widget.regexMatcher,
      )..addListener(_onChoicesChanged);
      _displayProjection = ChatDisplayProjection(_display!);
      _projectionSubscription = _chatScope!.listen(
        chatDisplayProjectionProvider(create),
        (previous, next) => _displayProjection!.show(next),
        fireImmediately: true,
      );
      _conversationState = ChatConversationStateViewModel(
        scope: _chatScope!,
        create: create,
      )..addListener(_onChoicesChanged);
      _modelChoices = ChatModelSelectionViewModel(widget.connectionRepository!)
        ..addListener(_onChoicesChanged);
      if (_model?.failure == ChatFailureKind.notConfigured) {
        unawaited(_modelChoices!.load());
      }
      _draft.addListener(_onDraftChanged);
      if (widget.transferRepository != null ||
          widget.transcriptExporter != null) {
        _transfer = ChatTransferViewModel(
          chat: _model!,
          repository: widget.transferRepository,
          readableExporter: widget.transcriptExporter,
        )..addListener(_onChoicesChanged);
      }
      if (widget.bookmarkRepository case final repository?) {
        _bookmarks = ChatBookmarksViewModel(repository)
          ..addListener(_onChoicesChanged);
        _bookmarks!.show(_model!.currentSession);
      }
      if (widget.historyRepository case final repository?) {
        _history = ChatHistoryViewModel(
          repository: repository,
          onChanged: _onChoicesChanged,
        );
        unawaited(_history!.load());
      }
    } else {
      _fixtureCharacter = widget.initialCharacter;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Personas are edited in the workshop; pick them up on the way back.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !_routeCurrent) {
      unawaited(_model?.refreshRestoredSessions());
      unawaited(_model?.refreshPersonas());
      unawaited(_model?.refreshActiveVariables());
      // 返回草稿动作弹层不应重新读取模型配置；当前侧栏或配置失败提示才需要刷新。
      if (_model?.failure == ChatFailureKind.notConfigured ||
          _scaffoldKey.currentState?.isEndDrawerOpen == true) {
        unawaited(_modelChoices?.load() ?? Future<void>.value());
      }
      // 子路由期间保留原生插件宿主；返回聊天页后再应用异步加载到的注册变更。
      _syncNativePluginHost();
    }
    _routeCurrent = current;
    _pluginExecutionController?.setDark(
      Theme.of(context).brightness == Brightness.dark,
    );
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final repositoriesChanged =
        oldWidget.pluginStateRepository != widget.pluginStateRepository ||
        oldWidget.pluginPackageRepository != widget.pluginPackageRepository ||
        oldWidget.pluginNetworkTransport != widget.pluginNetworkTransport ||
        oldWidget.tableRepository != widget.tableRepository ||
        oldWidget.conversationScopeOwnerFactory !=
            widget.conversationScopeOwnerFactory;
    if (oldWidget.sessionContributionFactory !=
        widget.sessionContributionFactory) {
      _disposeSessionContribution();
      _createSessionContribution();
    }
    if (oldWidget.pluginPackageRepository != widget.pluginPackageRepository) {
      _model?.updatePluginPackages(widget.pluginPackageRepository);
    }
    if (repositoriesChanged) {
      _clearNativeRuntimeChanges();
      _nativePluginHost?.dispose();
      _nativePluginHost = null;
      _sdkCardSurfaceRuntime.updateHost(null);
      _syncPluginExecutionController();
    } else if (oldWidget.nativePlugins != widget.nativePlugins) {
      // 父级重建会产生新的闭包；由实际注册列表比较决定是否替换宿主。
      _syncNativePluginHost();
    }
    final character = widget.initialCharacter;
    if (character != null && oldWidget.initialCharacter?.id != character.id) {
      if (_model != null) {
        _model!.selectCharacter(character);
      } else {
        _fixtureCharacter = character;
      }
    }
  }

  void _createSessionContribution() {
    final model = _model;
    final factory = widget.sessionContributionFactory;
    if (model == null || factory == null) return;
    final contribution = factory(
      ChatSessionContributionContext(
        model: model,
        characters: () => widget.characterRepository,
        context: () => context,
        isCurrent: () => mounted && identical(_model, model) && _ready,
      ),
    );
    _sessionContribution = contribution;
    contribution.addListener(_onSessionContributionChanged);
    contribution.synchronize();
  }

  void _disposeSessionContribution() {
    final contribution = _sessionContribution;
    _sessionContribution = null;
    contribution?.removeListener(_onSessionContributionChanged);
    contribution?.dispose();
  }

  void _onSessionContributionChanged() {
    if (!mounted) return;
    _syncNativePluginHost();
    setState(() {});
  }

  void _onChoicesChanged() {
    if (mounted) setState(() {});
  }

  NyxAppearance get _appearanceDefaults {
    if (widget.appearanceDefaults case final defaults?) return defaults;
    final tokens = context.nyx;
    final dark = tokens.brightness == Brightness.dark;
    return (
      mode: dark ? ThemeMode.dark : ThemeMode.light,
      lightPreset: dark ? NyxTheme.paperInk : tokens,
      darkPreset: dark ? tokens : NyxTheme.darkStar,
      layout: tokens.layoutMode,
      readingSize: tokens.readingSize,
      background: tokens.background,
      backgroundDim: tokens.backgroundDim,
      backgroundBlur: tokens.backgroundBlur,
      bubbleRadius: tokens.bubbleRadius,
      bubbleBlur: tokens.bubbleBlur,
      bubbleMaxWidth: tokens.bubbleMaxWidth,
      messageSpacing: tokens.messageSpacing,
      bubbleAlignment: tokens.bubbleAlignment,
      showAvatar: tokens.showAvatar,
      showName: tokens.showName,
      lineHeight: tokens.lineHeight,
      readingFont: tokens.readingFont,
    );
  }

  void _onModelChanged() {
    if (!mounted) return;
    final model = _model;
    if (model == null) return;
    if (_ready && !_perfReadyLogged) {
      _perfReadyLogged = true;
      nyxPerfTrace('chatPage.modelReady', {
        'sessionId': model.sessionId,
        'turns': model.turns.length,
      });
    }
    final sessionId = model.sessionId;
    final ready = _ready;
    final hostReady =
        widget.pluginStateRepository == null ||
        (_nativePluginHost != null &&
            _nativePluginHost!.isCurrent &&
            _nativePluginHost!.sessionId == sessionId);
    final streamingSameSession =
        model.busy &&
        hostReady &&
        _lastSyncedSessionId == sessionId &&
        _lastSyncedReady == ready;
    if (!streamingSameSession) {
      _lastSyncedSessionId = sessionId;
      _lastSyncedReady = ready;
      _syncNativePluginHost();
      _bookmarks?.show(
        model.isCurrentSessionDeleting ? null : model.currentSession,
      );
    }
    final wasBusy = _wasModelBusy;
    _wasModelBusy = model.busy;
    if (wasBusy && !model.busy && sessionId != null) {
      _maybeAutoGenerateReplyImage(model, sessionId);
    }
    if (_batchSelecting && (sessionId != _batchSessionId || model.busy)) {
      _batchSelecting = false;
      _batchSessionId = null;
      _batchSelectedKeys.clear();
    }
    setState(() {});
  }

  void _syncDraft() {
    final text = _inputState?.value.draft ?? '';
    if (_draft.text == text) return;
    _syncingDraft = true;
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _syncingDraft = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final model = _model;
      if (model != null) unawaited(model.flush());
    } else if (state == AppLifecycleState.resumed && _routeCurrent) {
      unawaited(_model?.refreshActiveVariables());
    }
  }

  @override
  void dispose() {
    _imageScheduler.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_presetChanges?.cancel());
    _pluginGateTimer?.cancel();
    _pluginGateTimer = null;
    _cardSurfacesKey.currentState?.releaseAll();
    _disposeSessionContribution();
    _pluginInteractions.dispose();
    _interactionContext = null;
    _clearNativeRuntimeChanges();
    _pluginExecutionController?.dispose();
    _pluginExecutionController = null;
    _nativePluginHost?.dispose();
    _nativePluginHost = null;
    _sdkCardSurfaceRuntime.updateHost(null);
    _unregisterBackupWriter?.call();
    _unregisterBackupWriter = null;
    _model?.autoSummary.removeListener(_onAutoSummaryChanged);
    _model?.compaction.removeListener(_onCompactionChanged);
    _model?.removeListener(_onModelChanged);
    _projectionSubscription?.close();
    _projectionSubscription = null;
    _conversationState?.removeListener(_onChoicesChanged);
    _conversationState?.dispose();
    _conversationState = null;
    _displayProjection = null;
    _inputSubscription?.close();
    _inputSubscription = null;
    _displaySubscription?.close();
    _displaySubscription = null;
    _titleSubscription?.close();
    _titleSubscription = null;
    _inputState?.dispose();
    _inputState = null;
    _displayState?.dispose();
    _displayState = null;
    _chatScope?.dispose();
    _chatScope = null;
    _model = null;
    _cardSessionHost = null;
    unawaited(_nativeRuntimeChanges?.cancel());
    _nativeRuntimeChanges = null;
    _missingCardRuntime = null;
    _modelChoices?.removeListener(_onChoicesChanged);
    _modelChoices?.dispose();
    _display?.removeListener(_onChoicesChanged);
    _display?.dispose();
    _history?.dispose();
    _transfer?.removeListener(_onChoicesChanged);
    _transfer?.dispose();
    _bookmarks?.removeListener(_onChoicesChanged);
    _bookmarks?.dispose();
    _draft.dispose();
    _draftFocus.dispose();
    super.dispose();
  }

  void _openHistory() {
    if (_drawerNavigating) return;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onOpenHistory?.call();
    _scaffoldKey.currentState?.openDrawer();
  }

  Future<void> _waitForDrawerDismissal(GlobalKey key) async {
    while (mounted && key.currentContext != null) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _drawerChanged(bool open, {bool end = false}) {
    if (open) {
      setState(() {
        if (end) {
          _sessionDrawerVisible = true;
        } else {
          _historyVisible = true;
        }
      });
      if (!end && _routeCurrent) unawaited(_model?.refreshRestoredSessions());
      return;
    }
    final key = end ? _sessionDrawerKey : _historyKey;
    unawaited(
      _waitForDrawerDismissal(key).then((_) {
        if (!mounted || key.currentContext != null) return;
        final scaffold = _scaffoldKey.currentState;
        if ((end ? scaffold?.isEndDrawerOpen : scaffold?.isDrawerOpen) ==
            true) {
          return;
        }
        setState(() {
          if (end) {
            _sessionDrawerVisible = false;
          } else {
            _historyVisible = false;
          }
        });
      }),
    );
  }

  void _handleChatBack(bool didPop, Object? result) {
    if (didPop || !_routeCurrent) return;
    // Flutter 在关闭动画开始时就移除 Drawer 的本地返回项；
    // 抽屉真正退场之前，返回仍只作用于本页浮层。
    if (_drawerActive) {
      _drawerNavigationRevision++;
      _scaffoldKey.currentState?.closeEndDrawer();
      _scaffoldKey.currentState?.closeDrawer();
    } else if (_searchOpen) {
      _closeSearch();
    } else if (_batchSelecting) {
      _clearBatchSelection();
    }
  }

  void _openSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searchOpen = true);
  }

  void _openStats() {
    final session = _model?.currentSession;
    if (session == null) return;
    unawaited(ChatPageActions.showSessionStats(context, session));
  }

  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searchOpen = false);
  }

  Future<void> _afterDrawer(
    FutureOr<void> Function() action, {
    bool end = false,
  }) async {
    if (!_routeCurrent) return;
    if (_drawerNavigating) {
      // 重复按下会令 Drawer 的拖动识别器暂停关闭动画；继续关闭但不再导航。
      _scaffoldKey.currentState?.closeDrawer();
      _scaffoldKey.currentState?.closeEndDrawer();
      return;
    }
    setState(() => _drawerNavigating = true);
    final revision = _drawerNavigationRevision;
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      final key = end ? _sessionDrawerKey : _historyKey;
      if (key.currentContext != null) {
        if (end) {
          _scaffoldKey.currentState?.closeEndDrawer();
        } else {
          _scaffoldKey.currentState?.closeDrawer();
        }
        await _waitForDrawerDismissal(key);
      }
      if (!mounted || !_routeCurrent || revision != _drawerNavigationRevision) {
        return;
      }
      await action();
    } finally {
      if (mounted) {
        setState(() => _drawerNavigating = false);
      }
    }
  }

  Future<void> _openCharacters({bool newSession = false}) async {
    if (!_ready) return;
    await _afterDrawer(() async {
      final character = await widget.onOpenCharacters();
      if (!mounted || character == null) return;
      if (_model != null) {
        if (newSession) {
          await _model!.newSession(character);
        } else {
          await _model!.selectCharacter(character);
        }
      } else {
        setState(() => _fixtureCharacter = character);
      }
    });
  }

  Future<void> _newSession() async {
    if (!_ready) return;
    if (_model?.character == null) {
      await _openCharacters(newSession: true);
      return;
    }
    await _afterDrawer(() async => _model?.newSession());
  }

  Future<void> _openSession(String id) async {
    if (!_ready || !_routeCurrent) return;
    if (_drawerNavigating) {
      _scaffoldKey.currentState?.closeDrawer();
      _scaffoldKey.currentState?.closeEndDrawer();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    // 先立即切换会话并启动新会话插件/卡片加载，再并行关闭侧栏动画，避免空等抽屉退场。
    _model?.openSession(id);
    _scaffoldKey.currentState?.closeDrawer();
  }

  @override
  Widget build(BuildContext context) {
    if (!_perfBuildLogged) {
      _perfBuildLogged = true;
      nyxPerfTrace('chatPage.firstBuild');
    }
    final model = _model;
    if (model == null) return _buildChat(context);
    // 卡片脚本在可见卡片面内按需运行，普通聊天不再拉起额外的隐藏 WebView。
    // 通用内核协议保留，但没有真实消费者时不为空握手维持第二个 renderer。
    final defaults = _appearanceDefaults;
    final session = model.currentSession;
    return ChatAppearanceScope(
      overrides: session?.appearanceOverrides,
      defaults: defaults,
      layoutOverride: _effectiveLayoutOverride(session, defaults),
      child: Builder(
        builder: (context) {
          _interactionContext = context;
          return PluginInteractionScope(
            service: _pluginInteractions,
            child:
                _sessionContribution?.wrapConversation(
                  context,
                  _buildChat(context),
                ) ??
                _buildChat(context),
          );
        },
      ),
    );
  }

  Widget _withRetainedCardSurfaces(
    BuildContext context,
    ChatViewModel? model,
    List<Widget> messages,
    Widget Function(ChatInlineCardBinding binding) buildConversation,
  ) {
    if (model == null) {
      return buildConversation(emptyChatInlineCardBinding);
    }
    final layout = context.nyx.layoutMode;
    final latest = messages.whereType<ChatDialogueMessage>().lastOrNull;
    final session = model.currentSession;
    final host = _nativePluginHost;
    final runtimes = <ChatCardSurfaceRuntime>[];
    if (session != null && host?.isCurrent == true) {
      final request = chatCardRuntimeRequest(session);
      final registry = host!.registry;
      final resolution = registry.cardRuntimeFor(request);
      final selected = resolution?.runtime;
      if (kDebugMode) {
        final payload =
            '{"session":"${session.id}","protocol":"${session.character.runtimeProtocolId}",'
            '"resolution":"${resolution?.runtime.runtimeType}","selected":"${selected.runtimeType}",'
            '"runtimes":${registry.cardRuntimes.length},"current":${host.isCurrent}}';
        if (payload != _lastSurfaceDebugPayload) {
          _lastSurfaceDebugPayload = payload;
          unawaited(() async {
            try {
              final dir = await getApplicationDocumentsDirectory();
              await File('${dir.path}/nyx-surface-debug.json')
                  .writeAsString(payload, flush: true);
            } on Object {
              // 调试日志写入失败不影响渲染。
            }
          }());
        }
      }
      if (selected is NyxCardRuntimeSurface) {
        runtimes.add(_sdkCardSurfaceRuntime);
      } else if (selected is ChatNativeCardRuntime) {
        runtimes.add(selected.cardSurface);
      } else if (resolution == null) {
        // Some native extensions also render content for plain cards.
        for (final item in registry.cardRuntimes) {
          if (item.value case ChatNativeCardRuntime(:final cardSurface)) {
            runtimes.add(cardSurface);
          }
        }
      }
    }
    final sessionId = session?.id;
    if (_pluginGateSessionId != sessionId) {
      _pluginGateTimer?.cancel();
      _pluginGateTimer = null;
      _pluginGateSessionId = sessionId;
      _pluginGateTimedOut = false;
      if (session != null) {
        warmChatCardAssets(widget.characterRepository, session.character);
      }
    }
    final expectsCardRuntime =
        runtimes.isEmpty &&
        !_pluginGateTimedOut &&
        session != null &&
        session.pluginGrants.any((grant) => !grant.isNativeCardGrant) &&
        projectChatSandboxDocuments(
              session,
              display: _display,
              streamOverride: model.deferredPresentationStream(session.id),
            ).messageKey !=
            null;
    final controller = _pluginExecutionController;
    Widget buildPool({required bool pluginLoading}) {
      return ChatCompatibilitySurfacePool(
        key: _cardSurfacesKey,
        runtimes: runtimes,
        chat: _cardSessionHost!,
        characters: widget.characterRepository,
        nativeHost: _nativePluginHost,
        display: _display,
        active: !_batchSelecting,
        inlineLayout: (layout, _nativePluginHost != null),
        inlineMessageFilter: layout == NyxLayoutMode.galgame && latest != null
            ? (messageKey) => latest.compatibilityMessageKey == messageKey
            : null,
        storageRepository: widget.cardStorageRepository,
        modelConnectionRepository: widget.connectionRepository,
        readVariables: (session, keys) =>
            widget.readCompatibilityVariables?.call(session) ??
            model.readCompatibilityVariables(session, keys),
        builder: (_, binding) => KeyedSubtree(
          key: _conversationKey,
          child: buildConversation((
            sessionId: binding.sessionId,
            messageKey: binding.messageKey,
            card: binding.card,
            segment: binding.segment,
            segments: binding.segments,
            loading: pluginLoading || binding.loading,
            isHistoricalMessage: binding.isHistoricalMessage,
            canLoadMessage: binding.canLoadMessage,
            onLoadMessage: binding.onLoadMessage,
            onReturnToLatest: binding.onReturnToLatest,
          )),
        ),
      );
    }

    if (!expectsCardRuntime) {
      _pluginGateTimer?.cancel();
      _pluginGateTimer = null;
      return buildPool(pluginLoading: false);
    }
    Widget buildGated(BuildContext context) {
      final awaiting =
          !_pluginGateTimedOut &&
          (controller == null || controller.awaitingStartup);
      if (awaiting) {
        _pluginGateTimer ??= Timer(const Duration(seconds: 4), () {
          _pluginGateTimer = null;
          if (mounted && !_pluginGateTimedOut) {
            setState(() => _pluginGateTimedOut = true);
          }
        });
      } else if (_pluginGateTimer != null) {
        _pluginGateTimer?.cancel();
        _pluginGateTimer = null;
      }
      return buildPool(pluginLoading: awaiting);
    }

    if (controller == null) return buildGated(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => buildGated(context),
    );
  }

  Widget _buildChat(BuildContext context) {
    final model = _model;
    if (model != null &&
        _nativePluginHost == null &&
        widget.pluginStateRepository != null &&
        model.sessionId != null &&
        _ready &&
        (_lastSyncedSessionId != model.sessionId ||
            _lastSyncedReady != _ready)) {
      _lastSyncedSessionId = model.sessionId;
      _lastSyncedReady = _ready;
      _syncNativePluginHost();
    }
    final character = _character;
    final status = model == null
        ? null
        : ChatSessionStatus(
            model: model,
            onConfigure: _openModelPicker,
            onNewResourceSend: model.sendWithCurrentResources,
            onChooseCharacter: _openCharacters,
            suppressNotConfigured:
                _modelChoices?.hasUsableTarget(
                  model.currentSession?.modelTarget,
                ) ??
                false,
          );
    final sessionTitle = _sessionTitle;
    final conversationState = _conversationState;
    final permissions = conversationState?.permissions;
    // 正文直接读取模型当前的不可变消息流；模型监听先于页面重建，避免流式增量等待 provider 下一轮重算。
    final messageStream = model == null
        ? conversationState?.messageStream
        : ChatMessageStreamState.fromSession(
            model.currentSession,
            streamOverride: model.deferredPresentationStream(
              model.currentSession?.id,
            ),
          );
    final generationState = conversationState?.generationState;
    final header = ChatPageHeaderSection(
      character: character,
      characterName: widget.characterName,
      sessionTitle: sessionTitle,
      fallbackTitle: widget.title,
      group: model?.currentSession?.group,
      groupSpeakerName: model?.currentSession?.groupSpeaker?.name,
      diagnosticCount: _sessionContribution?.diagnosticCount ?? 0,
      isGenerating: generationState?.busy == true,
      generatingLabel: model?.impersonating == true
          ? NyxStrings.tr(context, '正在代写', 'Impersonating')
          : NyxStrings.tr(context, '正在回应', 'Responding'),
      onShowDiagnostics: () => _sessionContribution?.showDiagnostics(context),
      onOpenHistory: _openHistory,
      onOpenSessionContext: () {
        if (_drawerNavigating) return;
        FocusManager.instance.primaryFocus?.unfocus();
        widget.onOpenSessionContext?.call();
        unawaited(_modelChoices?.load() ?? Future<void>.value());
        unawaited(_model?.refreshPersonas());
        _scaffoldKey.currentState?.openEndDrawer();
      },
    );
    final openingIndex = model?.currentSession?.openingIndex ?? -1;
    final openingCount = model?.currentSession?.openingChoices.length ?? 0;
    final greetingControls = permissions?.canChangeOpening == true
        ? ChatGreetingButton(
            index: openingIndex,
            count: openingCount,
            onPrevious: openingIndex > 0
                ? () {
                    final token = model!.captureSettings();
                    if (token != null) {
                      model.selectOpening(token, openingIndex - 1);
                    }
                  }
                : null,
            onNext: openingIndex >= 0 && openingIndex + 1 < openingCount
                ? () {
                    final token = model!.captureSettings();
                    if (token != null) {
                      model.selectOpening(token, openingIndex + 1);
                    }
                  }
                : null,
            onPressed: () => ChatSessionSettingsRoutes.openGreeting(
              context: context,
              model: model!,
              defaults: _appearanceDefaults,
            ),
          )
        : null;
    final messages = presentChatMessages(
      character: character,
      characterDisplayName: model?.currentSession?.displayCharacterName,
      opening:
          messageStream?.opening ??
          (character == null
              ? ''
              : previewCharacterText(character, character.openingMessage)),
      turns: messageStream?.turns ?? const [],
      entries: messageStream?.entries,
      group: model?.currentSession?.group,
      fixtures: model == null ? widget.messages : const [],
      display: _display,
      sessionId: model?.sessionId,
      generatingReasoning: generationState?.generatingReasoning,
      onCopy: model == null ? null : _copyMessageText,
      onEdit: permissions?.canEditMessages == true ? _editMessage : null,
      openingVisibility:
          messageStream?.openingVisibility ?? ChatMessageVisibility.visible,
      actions: model == null ? null : ChatMessageActions(context, model),
      bookmarks: _bookmarks,
      onBookmark: _bookmarks == null ? null : _toggleBookmark,
      batchSelectedKeys: _batchSelecting ? _batchSelectedKeys : const {},
      onSelectToHere: permissions?.canChangeModel == true
          ? _selectBatchToHere
          : null,
      onToggleBatchSelect: _batchSelecting ? _toggleBatchKey : null,
      openingControls: greetingControls,
      pendingTurn: messageStream?.pendingTurn,
    );
    final contributionComposer = _nativePluginHost == null
        ? null
        : _sessionContribution?.buildComposer(context, _nativePluginHost!);
    final page = Scaffold(
      key: _scaffoldKey,
      resizeToAvoidBottomInset: true,
      onDrawerChanged: _drawerChanged,
      onEndDrawerChanged: (open) => _drawerChanged(open, end: true),
      drawer: ChatPageHistoryDrawer(
        drawerKey: _historyKey,
        model: model,
        history: _history,
        ready: _ready,
        onOpenCharacters: () => unawaited(_openCharacters()),
        onOpenStudio: () => unawaited(_afterDrawer(widget.onOpenStudio)),
        onImport: () => unawaited(_afterDrawer(widget.onOpenImport)),
        onNewSession: model == null ? null : _newSession,
        onOpenSession: _openSession,
      ),
      endDrawer: ChatPageSessionDrawer(
        drawerKey: _sessionDrawerKey,
        model: model,
        bookmarks: _bookmarks,
        modelChoices: _modelChoices,
        transfer: _transfer,
        presetNames: {
          for (final entry in _presetNames.entries)
            if (!(model?.currentSession?.resources.hiddenResourceIds.contains(
                  entry.key,
                ) ??
                false))
              entry.key: entry.value,
          for (final preset
              in model?.currentSession?.resources.bodyOverrides?.presets ??
                  const <Preset>[])
            if (!(model?.currentSession?.resources.hiddenResourceIds.contains(
                  preset.id,
                ) ??
                false))
              preset.id: preset.name,
        },
        pluginExports: ChatPageActions.pluginExports(
          context,
          _nativePluginHost,
        ),
        hasSession: model == null ? character != null : model.sessionId != null,
        canChangeModel: permissions?.canChangeModel ?? true,
        canUsePlugins: model == null
            ? widget.onOpenPlugins != null
            : widget.pluginPackageRepository != null &&
                  widget.pluginStateRepository != null,
        hasTransferRepository: widget.transferRepository != null,
        hasTranscriptExporter: widget.transcriptExporter != null,
        onNavigateAfterClose: (open) =>
            unawaited(_afterDrawer(open, end: true)),
        onOpenBookmarks: _bookmarks == null ? null : _openBookmarks,
        onOpenSampling: model == null
            ? null
            : () => ChatSessionSettingsRoutes.openSampling(
                context: context,
                model: model,
                defaults: _appearanceDefaults,
              ),
        onOpenCharacterOverrides: model == null
            ? null
            : () => ChatSessionSettingsRoutes.openCharacterOverrides(
                context: context,
                model: model,
                defaults: _appearanceDefaults,
              ),
        onOpenSessionNote: model == null ? null : _openSessionNote,
        onOpenStoryScript: model == null ? null : _openStoryScript,
        onOpenSessionMemory: model == null || widget.memoryRepository == null
            ? null
            : _openSessionMemory,
        onOpenVisualStudio: model?.sessionId == null
            ? null
            : () => _openVisualStudio(),
        autoGenerateImages: model?.sessionId == null
            ? false
            : _imageScheduler.stateOf(model!.sessionId!).autoGenerateImages,
        onToggleAutoGenerateImages: model?.sessionId == null
            ? null
            : (enabled) {
                unawaited(
                  _imageScheduler
                      .setAutoGenerateImages(
                        sessionId: model!.sessionId!,
                        enabled: enabled,
                      )
                      .then((_) {
                        if (mounted) setState(() {});
                      }),
                );
              },
        onOpenAppearance: _openSessionAppearance,
        onOpenModelSettings: _openModelPicker,
        onUseGlobalModel: _useGlobalModel,
        onOpenPersona: model == null || widget.personaRepository == null
            ? null
            : _openPersonaPicker,
        onOpenGroup: model == null ? null : _openGroupSettings,
        onOpenPresets: () => _openSessionResource(
          ResourceKind.preset,
          NyxStrings.tr(context, '预设', 'Presets'),
          widget.onOpenPresets,
        ),
        onOpenPlugins: _openSessionPlugins,
        onOpenQuickPhrases: () => _openSessionResource(
          ResourceKind.quickPhrase,
          NyxStrings.tr(context, '快捷短语', 'Quick phrases'),
          widget.onOpenQuickPhrases,
        ),
        onOpenLorebooks: () => _openSessionResource(
          ResourceKind.worldbook,
          NyxStrings.tr(context, '世界书', 'Worldbooks'),
          widget.onOpenLorebooks,
        ),
        onOpenRegex: () => _openSessionResource(
          ResourceKind.regex,
          NyxStrings.tr(context, '正则', 'Regex'),
          widget.onOpenRegex,
        ),
        onOpenSearch: _openSearch,
        // 右侧入口已由 onNavigateAfterClose 等待侧栏关闭，不能再进入 _afterDrawer。
        onRestart: model == null
            ? null
            : () {
                if (_ready) unawaited(model.newSession());
              },
        onOpenStats: model == null ? null : _openStats,
        onPreviewPrompt: model == null ? null : _openPromptPreview,
        onOpenTables: model == null || widget.tableRepository == null
            ? null
            : _openSessionTables,
        onOpenRules: model?.sessionId == null || widget.ruleRepository == null
            ? null
            : _openSessionRules,
        onClose: () => _scaffoldKey.currentState?.closeEndDrawer(),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: _withRetainedCardSurfaces(
          context,
          model,
          messages,
          (binding) => _withNativePluginScope(
            ImageGenerationScope(
              scheduler: _imageScheduler,
              sessionId: model?.sessionId,
              onOpenStudio: ({messageKey, sceneText}) => _openVisualStudio(
                messageKey: messageKey,
                sceneText: sceneText,
              ),
              onOpenSettings: _openImageGenerationSettings,
              child: ChatPageComposerAttachmentScope(
                model: model,
                repository: widget.imageRepository,
                child: ChatConversation(
                  key: ValueKey(
                    model?.sessionId ?? character?.id ?? 'unselected',
                  ),
                  header: header,
                  searchOpen: _searchOpen,
                  bookmarkTarget: _bookmarks?.target,
                  bookmarkRequest: _bookmarks?.navigationRequest ?? 0,
                  onCloseBookmark: _bookmarks?.closeNavigation,
                  onSearchQueryChanged: widget.onSearchQueryChanged,
                  onCloseSearch: _closeSearch,
                  transcriptLoading: binding.loading,
                  wrapTranscript: (transcript, {required active}) {
                    // 展开编辑器时对话子树已 Offstage，继续保留楼层挂载。
                    return ChatInlineCompatibilityScope(
                      messageKey: binding.messageKey,
                      card: binding.card,
                      segment: binding.segment == null
                          ? null
                          : (
                              start: binding.segment!.start,
                              end: binding.segment!.end,
                              frameIndex: binding.segment!.frameIndex,
                            ),
                      segments: [
                        for (final slot in binding.segments)
                          (
                            start: slot.segment.start,
                            end: slot.segment.end,
                            frameIndex: slot.segment.frameIndex,
                            card: slot.card,
                          ),
                      ],
                      isHistoricalMessage: binding.isHistoricalMessage,
                      canLoadMessage: binding.canLoadMessage,
                      onLoadMessage: binding.onLoadMessage,
                      onReturnToLatest: binding.onReturnToLatest,
                      child: transcript,
                    );
                  },
                  messages: messages,
                  emptyState: !_ready && status != null
                      ? status
                      : ChatEmptyState(
                          onOpenCharacters: _openCharacters,
                          onOpenImport: widget.onOpenImport,
                          hasCharacter: character != null,
                          onOpenHistory:
                              model != null &&
                                  model.sessionId == null &&
                                  model.sessions.isNotEmpty
                              ? _openHistory
                              : null,
                          greetingControls: greetingControls,
                        ),
                  draftController: model == null
                      ? widget.draftController
                      : _draft,
                  draftFocusNode: model == null ? null : _draftFocus,
                  inputEnabled: _ready,
                  inputState: _inputState,
                  displayState: _displayState,
                  onOpenActions: () => _openComposerActions(context),
                  stageBackground: widget.stageBackground,
                  stageSprite: widget.stageSprite,
                  onSend: model == null ? widget.onSend : null,
                  onSubmit: model?.send,
                  onStop: model?.stop,
                  status: _ready ? status : null,
                  bottomOverlay: _batchSelecting
                      ? ChatBatchActionBar(
                          selectedCount: _batchSelectedKeys.length,
                          busy: _batchBusy,
                          onHide: () => _applyBatchVisibility(
                            ChatMessageVisibility.hidden,
                          ),
                          onFold: () => _applyBatchVisibility(
                            ChatMessageVisibility.folded,
                          ),
                          onRestore: () => _applyBatchVisibility(
                            ChatMessageVisibility.visible,
                          ),
                          onDelete: () => _applyBatchVisibility(
                            ChatMessageVisibility.deleted,
                          ),
                          onCancel: _clearBatchSelection,
                        )
                      : null,
                  pluginPanel: _withNativeScriptButtons(
                    ChatPageComposerPanels(
                      model: model,
                      ready: _ready,
                      canChangeModel: permissions?.canChangeModel ?? true,
                      pluginExecutionController: _pluginExecutionController,
                      nativeCardScript: contributionComposer,
                      cardSessionPort: _cardSessionPort,
                      onOpenGroupSettings: () =>
                          unawaited(_openGroupSettings()),
                      onOpenPluginSettings: _openSessionPlugins,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return PopScope<Object?>(
      canPop: !_drawerActive && !_searchOpen && !_batchSelecting,
      onPopInvokedWithResult: _handleChatBack,
      child: AbsorbPointer(absorbing: _drawerNavigating, child: page),
    );
  }
}

extension on _ChatPageState {
  void _openImageGenerationSettings() {
    Navigator.of(context).pushNamed(NyxRoutes.imageGeneration);
  }

  void _maybeAutoGenerateReplyImage(ChatViewModel model, String sessionId) {
    final visualState = _imageScheduler.stateOf(sessionId);
    if (!visualState.autoGenerateImages) return;
    final turns = model.turns;
    if (turns.isEmpty) return;
    final lastTurn = turns.last;
    if (lastTurn.replies.isEmpty) return;
    final replyIndex = lastTurn.selectedReply.clamp(
      0,
      lastTurn.replies.length - 1,
    );
    final replyText = lastTurn.replies[replyIndex].text.trim();
    if (replyText.isEmpty) return;
    final messageKey = '$sessionId/reply/${lastTurn.id}';
    if (_autoImageTriggeredKeys.contains(messageKey)) return;
    _autoImageTriggeredKeys.add(messageKey);
    unawaited(() async {
      final character = _character;
      final persona = model.persona;
      await _imageScheduler.seedDefaultCast(
        sessionId: sessionId,
        characterName: character?.name ?? '',
        characterAppearance: character?.description ?? '',
        characterPortraitPath: character?.portraitPath,
        personaName: persona?.name,
        personaAppearance: persona?.description ?? '',
      );
      final storyContext = await _buildVisualStoryContext(model);
      if (!mounted) return;
      await _imageScheduler.autoGenerateForMessage(
        sessionId: sessionId,
        messageKey: messageKey,
        sceneText: replyText,
        storyContextText: storyContext,
      );
    }());
  }

  void _onAutoSummaryChanged() {
    final model = _model;
    if (model == null) return;
    final serial = model.autoSummary.savedSerial;
    if (serial == _lastObservedAutoSummarySerial) return;
    _lastObservedAutoSummarySerial = serial;
    unawaited(_syncSessionCastInBackground());
  }

  void _onCompactionChanged() {
    final model = _model;
    if (model == null) return;
    final serial = model.compaction.compactedSerial;
    if (serial == _lastObservedCompactionSerial) return;
    _lastObservedCompactionSerial = serial;
    unawaited(_syncSessionCastInBackground());
  }

  Future<void> _syncSessionCastInBackground() async {
    if (_backgroundCastSyncRunning || !mounted) return;
    final model = _model;
    final sessionId = model?.sessionId;
    if (model == null || sessionId == null) return;
    _backgroundCastSyncRunning = true;
    try {
      final contextText = await _buildVisualStoryContext(model);
      if (contextText.trim().isEmpty || !mounted) return;
      await _imageScheduler.extractAndMergeCast(
        sessionId: sessionId,
        contextText: contextText,
      );
    } catch (_) {
      // 后台增量提炼失败时静默跳过，不影响聊天与记忆主流程。
    } finally {
      _backgroundCastSyncRunning = false;
    }
  }

  Future<String> _buildVisualStoryContext(ChatViewModel model) async {
    final character = _character;
    final persona = model.persona;
    final session = model.currentSession;
    final contextBuffer = StringBuffer();
    if (character != null) {
      contextBuffer.writeln('【角色卡：${character.name}】');
      if (character.description.trim().isNotEmpty) {
        contextBuffer.writeln(character.description.trim());
      }
      if (character.personality.trim().isNotEmpty) {
        contextBuffer.writeln('性格：${character.personality.trim()}');
      }
      if (character.scenario.trim().isNotEmpty) {
        contextBuffer.writeln('背景与世界观：${character.scenario.trim()}');
      }
      contextBuffer.writeln();
    }
    if (persona != null && persona.name.trim().isNotEmpty) {
      contextBuffer.writeln('【玩家人设：${persona.name}】');
      if (persona.description.trim().isNotEmpty) {
        contextBuffer.writeln(persona.description.trim());
      }
      contextBuffer.writeln();
    }
    if (session != null && widget.resourceRepository != null) {
      try {
        final catalog = await widget.resourceRepository!.load();
        final wbIds = <String>{
          ...session.resources.worldbookIds,
          if (session.resources.characterWorldbookId != null)
            session.resources.characterWorldbookId!,
        };
        if (wbIds.isNotEmpty) {
          final wbBuffer = StringBuffer();
          var chars = 0;
          for (final wb in catalog.worldbooks) {
            if (!wbIds.contains(wb.id)) continue;
            for (final entry in wb.entries) {
              if (!entry.enabled || entry.content.trim().isEmpty) continue;
              final line =
                  '${entry.name.trim().isNotEmpty ? '${entry.name.trim()}：' : ''}${entry.content.trim()}';
              if (chars + line.length > 2600) break;
              wbBuffer.writeln(line);
              chars += line.length;
            }
          }
          if (wbBuffer.isNotEmpty) {
            contextBuffer.writeln('【世界书设定】');
            contextBuffer.write(wbBuffer);
            contextBuffer.writeln();
          }
        }
      } catch (_) {}
    }
    final compactionSummary = session?.compaction.summary.trim() ?? '';
    if (compactionSummary.isNotEmpty) {
      contextBuffer.writeln('【早期剧情摘要】');
      contextBuffer.writeln(compactionSummary);
      contextBuffer.writeln();
    }
    final recentTurns = model.turns.length > 10
        ? model.turns.sublist(model.turns.length - 10)
        : model.turns;
    if (recentTurns.isNotEmpty) {
      contextBuffer.writeln('【最近剧情】');
      for (final turn in recentTurns) {
        final userText = turn.userText.trim();
        if (userText.isNotEmpty) {
          contextBuffer.writeln('${persona?.name ?? '用户'}：$userText');
        }
        if (turn.replies.isNotEmpty) {
          final replyIndex = turn.selectedReply.clamp(
            0,
            turn.replies.length - 1,
          );
          final replyText = turn.replies[replyIndex].text.trim();
          if (replyText.isNotEmpty) {
            contextBuffer.writeln('${character?.name ?? '角色'}：$replyText');
          }
        }
      }
    }
    return contextBuffer.toString();
  }

  Future<void> _openVisualStudio({
    String? messageKey,
    String? sceneText,
    int initialTab = 0,
  }) async {
    final model = _model;
    final sessionId = model?.sessionId;
    if (model == null || sessionId == null) return;

    final character = _character;
    final persona = model.persona;
    await _imageScheduler.seedDefaultCast(
      sessionId: sessionId,
      characterName: character?.name ?? '',
      characterAppearance: character?.description ?? '',
      characterPortraitPath: character?.portraitPath,
      personaName: persona?.name,
      personaAppearance: persona?.description ?? '',
    );

    final contextText = await _buildVisualStoryContext(model);

    if (!mounted) return;
    await showSessionVisualStudioSheet(
      context: context,
      scheduler: _imageScheduler,
      sessionId: sessionId,
      storyContextText: contextText,
      onOpenImageSettings: _openImageGenerationSettings,
      onUseCastAsSessionPersona: widget.personaRepository == null
          ? null
          : (member) => _useCastMemberAsSessionPersona(model, member),
      messageKey: messageKey,
      initialSceneText: sceneText,
      initialTab: initialTab,
    );
  }

  Future<bool> _useCastMemberAsSessionPersona(
    ChatViewModel model,
    VisualCastMember member,
  ) async {
    final repo = widget.personaRepository;
    if (repo == null) return false;
    try {
      String? avatarId;
      if (member.referenceImagePaths.isNotEmpty) {
        final bytes = await _imageScheduler.loadImageBytes(
          member.referenceImagePaths.first,
        );
        if (bytes != null && bytes.isNotEmpty) {
          try {
            avatarId = await const PersonaAvatarStore().importImage(bytes);
          } catch (_) {}
        }
      }
      final library = await repo.load();
      Persona? target;
      for (final existing in library.personas) {
        if (existing.name.trim().toLowerCase() ==
            member.name.trim().toLowerCase()) {
          target = existing;
          break;
        }
      }
      if (target == null) {
        final created = Persona(
          id: 'persona-cast-${DateTime.now().millisecondsSinceEpoch}',
          name: member.name.trim(),
          description: member.appearancePrompt.trim(),
          avatarId: avatarId,
        );
        await repo.save(library.withPersona(created));
        target = created;
      } else if (avatarId != null ||
          (target.description.trim().isEmpty &&
              member.appearancePrompt.trim().isNotEmpty)) {
        final updated = Persona(
          id: target.id,
          name: target.name,
          description: target.description.trim().isNotEmpty
              ? target.description
              : member.appearancePrompt.trim(),
          placement: target.placement,
          depth: target.depth,
          role: target.role,
          avatarId: avatarId ?? target.avatarId,
          title: target.title,
          lorebook: target.lorebook,
          connections: target.connections,
        );
        await repo.save(library.withPersona(updated));
        target = updated;
      }
      await model.refreshPersonas();
      final token = model.captureSettings();
      if (token == null) return false;
      return model.setPersona(token, target.id);
    } catch (_) {
      return false;
    }
  }

  /// 仅调试构建：文档目录存在 debug-new-session 时自动重建会话，
  /// 让授权按当前安装摘要重新签发，便于端到端验证。
  Future<void> _maybeDebugNewSession() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final marker = File('${directory.path}/debug-new-session');
      if (!await marker.exists()) return;
      final characterId = (await marker.readAsString()).trim();
      if (characterId.isEmpty) return;
      for (var attempt = 0; attempt < 40; attempt++) {
        final model = _model;
        if (model != null && model.catalogReady) {
          if (await model.debugNewSessionFor(characterId)) {
            await marker.delete();
            return;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } on Object {
      // 调试观测辅助失败不影响会话。
    }
  }
}
