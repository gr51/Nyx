// 组装聊天与会话侧栏，将真实消息、离线卡片和临时推理投影接入界面。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, listEquals;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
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

  static String _batchKey(ChatMessagePart part, String? turnId) =>
      '${part.name}:${turnId ?? ''}';

  void _clearBatchSelection() {
    if (!_batchSelecting && _batchSelectedKeys.isEmpty) return;
    setState(() {
      _batchSelecting = false;
      _batchSessionId = null;
      _batchSelectedKeys.clear();
    });
  }

  List<(ChatMessagePart, String?)> _orderedBatchItems(ChatSession session) {
    final items = <(ChatMessagePart, String?)>[];
    if (session.openingText.trim().isNotEmpty &&
        session.openingVisibility != ChatMessageVisibility.deleted) {
      items.add((ChatMessagePart.opening, null));
    }
    for (final turn in session.turns) {
      if (turn.userVisibility != ChatMessageVisibility.deleted) {
        items.add((ChatMessagePart.user, turn.id));
      }
      if (turn.assistantVisibility != ChatMessageVisibility.deleted) {
        items.add((ChatMessagePart.assistant, turn.id));
      }
    }
    return items;
  }

  void _selectBatchToHere(ChatMessagePart part, String? turnId) {
    final model = _model;
    final session = model?.currentSession;
    if (model == null || session == null || !model.canChangeModel) return;
    final items = _orderedBatchItems(session);
    if (items.isEmpty) return;
    setState(() {
      _batchSelecting = true;
      _batchSessionId = session.id;
      _batchSelectedKeys
        ..clear()
        ..addAll(items.map((item) => _batchKey(item.$1, item.$2)));
    });
  }

  Future<void> _copyMessageText(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showNyxNotice(context, '已复制内容');
    } on Exception {
      if (mounted) showNyxNotice(context, '复制失败，请重试', isError: true);
    }
  }

  void _toggleBatchKey(ChatMessagePart part, String? turnId) {
    if (!_batchSelecting) return;
    final key = _batchKey(part, turnId);
    setState(() {
      if (!_batchSelectedKeys.remove(key)) {
        _batchSelectedKeys.add(key);
      }
      if (_batchSelectedKeys.isEmpty) {
        _batchSelecting = false;
        _batchSessionId = null;
      }
    });
  }

  Future<void> _applyBatchVisibility(ChatMessageVisibility visibility) async {
    final model = _model;
    final session = model?.currentSession;
    if (model == null ||
        session == null ||
        _batchBusy ||
        _batchSelectedKeys.isEmpty) {
      return;
    }
    final openingKey = _batchKey(ChatMessagePart.opening, null);
    final selectedKeys = visibility == ChatMessageVisibility.deleted
        ? _batchSelectedKeys.where((key) => key != openingKey).toSet()
        : _batchSelectedKeys;
    if (selectedKeys.isEmpty) {
      showNyxNotice(context, '默认开场白不能删除');
      _clearBatchSelection();
      return;
    }
    if (visibility == ChatMessageVisibility.deleted &&
        ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await ChatPageActions.confirmBatchDelete(
        context,
        selectedKeys.length,
      );
      if (!confirmed || !mounted) return;
    }
    final targets = <ChatMessageTarget>[];
    for (final item in _orderedBatchItems(session)) {
      if (!selectedKeys.contains(_batchKey(item.$1, item.$2))) continue;
      final target = model.captureMessage(item.$1, item.$2);
      if (target != null) targets.add(target);
    }
    if (targets.isEmpty) {
      _clearBatchSelection();
      return;
    }
    setState(() => _batchBusy = true);
    try {
      final ok = await model.applyBatchVisibility(targets, visibility);
      if (!mounted) return;
      if (!ok) {
        showNyxNotice(context, '消息已变化，批量操作未执行，请重试。', isError: true);
      }
      _clearBatchSelection();
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  void _focusDraftWithCursor(int cursor) {
    if (!mounted) return;
    final clamped = cursor.clamp(0, _draft.text.length);
    _draftFocus.requestFocus();
    _draft.value = _draft.value.copyWith(
      selection: TextSelection.collapsed(offset: clamped),
      composing: TextRange.empty,
    );
    SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  }

  int _insertDraftWrapper(String open, String close) {
    final value = _draft.value;
    final selection = value.selection;
    final text = value.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final selected = text.substring(start, end);
    final updated =
        '${text.substring(0, start)}$open$selected$close${text.substring(end)}';
    final cursor = selected.isEmpty
        ? start + open.length
        : start + open.length + selected.length + close.length;
    _draft.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: cursor),
    );
    return cursor;
  }

  Future<void> _openPromptPreview() async {
    final model = _model;
    if (model == null || _promptPreviewOpen) return;
    final request = model.capturePromptPreview();
    if (request == null) return;
    _promptPreviewOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        sheetAnimationStyle: NyxMotion.reduced(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => ChatPromptPreviewSheet(model: model, request: request),
      );
    } finally {
      _promptPreviewOpen = false;
    }
  }

  bool _historyVisible = false;
  bool _sessionDrawerVisible = false;
  bool _drawerNavigating = false;
  int _drawerNavigationRevision = 0;
  bool _routeCurrent = true;

  bool get _drawerActive =>
      _historyVisible || _sessionDrawerVisible || _drawerNavigating;

  CharacterCard? get _character => _model?.character ?? _fixtureCharacter;
  bool get _ready =>
      !(_model?.loading ?? false) && !(_model?.loadFailed ?? false);

  @override
  void initState() {
    super.initState();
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
            builder: (_) => ChatDefaultPluginPicker(
              installations: installations,
            ),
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
        cardRuntimeTextRewriter: () => _nativePluginHost?.cardRuntimeTextRewriter,
        debugActivePlugins: () =>
            _nativePluginHost?.debugActivePluginIds ?? const [],
      );
      _model = _chatScope!.read(chatViewModelProvider(create));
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

  Future<void> _openModelPicker() async {
    final model = _model;
    if (model == null) {
      widget.onOpenModelSettings?.call();
      return;
    }
    await ChatSessionSettingsRoutes.openModel(
      context: context,
      model: model,
      repository: widget.connectionRepository!,
      defaults: _appearanceDefaults,
    );
    if (mounted) await _modelChoices?.load();
  }

  void _useGlobalModel() {
    final token = _model?.captureSettings();
    if (token != null) _model!.setModelTarget(token, null);
  }

  void _openPersonaPicker() {
    unawaited(
      ChatSessionSettingsRoutes.openPersona(
        context: context,
        model: _model!,
        defaults: _appearanceDefaults,
      ),
    );
  }

  void _openSessionNote() {
    final model = _model;
    if (model == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openSessionNote(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
      ),
    );
  }

  void _openStoryScript() {
    final model = _model;
    if (model == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openStoryScript(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
      ),
    );
  }

  Future<void> _openGroupSettings() async {
    final model = _model;
    final token = model?.captureSettings();
    final session = model?.currentSession;
    if (model == null || token == null || session == null) return;
    final initial =
        session.group ??
        ChatGroup(members: [ChatGroupMember(character: session.character)]);
    final repository = widget.characterRepository;
    List<CharacterCard> available = const [];
    if (repository != null) {
      try {
        available = await repository.loadImported();
      } catch (_) {
        if (mounted) {
          showNyxNotice(context, '角色库暂时无法读取', isError: true);
        }
        return;
      }
    }
    if (!mounted || !model.isSettingsCurrent(token)) return;
    final edited = await Navigator.of(context).push<ChatGroup>(
      MaterialPageRoute(
        builder: (_) => ChatGroupSettingsPage(
          initialGroup: initial,
          availableCharacters: available,
        ),
      ),
    );
    if (edited == null || !model.isSettingsCurrent(token)) return;
    // 只剩会话角色时回到单角色会话，不保留空壳群聊标记。
    final value = edited.members.length == 1 ? null : edited;
    final saved = await model.setGroup(token, value, expected: session.group);
    if (!saved && mounted && model.isSettingsCurrent(token)) {
      showNyxNotice(context, '群聊设置未保存，请重试', isError: true);
    }
  }

  Future<void> _openSessionMemory() async {
    final model = _model;
    final repo = widget.memoryRepository;
    final tables = widget.tableRepository;
    final token = model?.captureSettings();
    if (model == null || repo == null || token == null) return;
    final session = model.currentSession!;
    final title = session.title;
    final appearance = session.appearanceOverrides;
    final defaults = _appearanceDefaults;
    final tableSource = tables == null
        ? null
        : model.captureTableExtractionSource(token);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatAppearanceScope(
            overrides: appearance,
            defaults: defaults,
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) {
                final liveSession = model.isSettingsCurrent(token)
                    ? model.currentSession ?? session
                    : session;
                return MemorySettingsPage(
                  repository: model.isSettingsCurrent(token) ? repo : null,
                  registerBackupWriter: widget.registerBackupWriter,
                  sessionId: token.sessionId,
                  sessionTitle: title,
                  characterId: liveSession.promptCharacter.id,
                  characterName: liveSession.isGroup
                      ? liveSession.promptCharacter.name
                      : liveSession.displayCharacterName,
                  memoryVectors: model.isSettingsCurrent(token)
                      ? widget.memoryVectors
                      : null,
                  canGenerateSummary: model.canGenerateMemorySummary(token),
                  onStartSummary: () => model.startMemorySummary(token),
                  autoSummary: model.isSettingsCurrent(token)
                      ? model.autoSummary
                      : null,
                  tablesTabBuilder:
                      tables != null &&
                          tableSource != null &&
                          model.isSettingsCurrent(token)
                      ? (_) => TablesPage(
                          repository: tables,
                          sessionId: token.sessionId,
                          extractor: tableSource.extractor,
                          captureApprovalGuard:
                              tableSource.captureApprovalGuard,
                          sourceChanges: tableSource.sourceChanges,
                          embedded: true,
                        )
                      : null,
                  onConfigureModel: () {
                    if (model.isSettingsCurrent(token)) {
                      unawaited(_openModelPicker());
                    }
                  },
                );
              },
            ),
          ),
        ),
      );
    } finally {
      if (tableSource != null) model.releaseTableExtractionSource(tableSource);
    }
  }

  Future<void> _openSessionTables() async {
    final model = _model;
    final tables = widget.tableRepository;
    final token = model?.captureSettings();
    if (model == null || tables == null || token == null) return;
    final session = model.currentSession!;
    final source = model.captureTableExtractionSource(token);
    if (source == null) return;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatAppearanceScope(
            overrides: session.appearanceOverrides,
            defaults: _appearanceDefaults,
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) => model.isSettingsCurrent(token)
                  ? TablesPage(
                      repository: tables,
                      sessionId: token.sessionId,
                      extractor: source.extractor,
                      captureApprovalGuard: source.captureApprovalGuard,
                      sourceChanges: source.sourceChanges,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );
    } finally {
      model.releaseTableExtractionSource(source);
    }
  }

  String? _galgameDisabledReason(ChatSession? session) =>
      hasActiveCardSurfaceRuntime(session, _nativePluginHost)
      ? chatCardSurfaceGalgameDisabledReason
      : null;

  NyxLayoutMode? _effectiveLayoutOverride(
    ChatSession? session,
    NyxAppearance defaults,
  ) {
    if (!hasActiveCardSurfaceRuntime(session, _nativePluginHost)) return null;
    final resolved = ChatAppearanceAdapter.resolve(
      session?.appearanceOverrides,
      defaults,
    ).layout;
    return resolved == NyxLayoutMode.galgame ? NyxLayoutMode.bubble : null;
  }

  void _openSessionAppearance() {
    final model = _model;
    if (model == null) {
      widget.onOpenAppearance?.call();
      return;
    }
    unawaited(
      ChatSessionSettingsRoutes.openAppearance(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
        galgameDisabledReason: _galgameDisabledReason(model.currentSession),
      ),
    );
  }

  Future<void> _loadPresetNames() async {
    try {
      final repository = widget.resourceRepository!;
      final Map<String, String> names;
      if (repository is ResourceCatalogQueryRepository) {
        final meta = await (repository as ResourceCatalogQueryRepository)
            .loadMeta();
        names = {
          for (final preset in meta.summariesFor(ResourceKind.preset))
            preset.id: preset.name,
        };
      } else {
        final catalog = await repository.load();
        names = {
          for (final preset in catalog.presets) preset.id: preset.name,
        };
      }
      if (!mounted) return;
      setState(() {
        _presetNames = names;
      });
    } catch (_) {
      // 读取失败时侧栏回退为“已指定”。
    }
  }

  void _openSessionResource(
    ResourceKind kind,
    String title,
    VoidCallback? fixture,
  ) {
    final model = _model;
    if (model == null) {
      fixture?.call();
      return;
    }
    final token = model.captureSettings();
    if (token == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openResource(
        context: context,
        model: model,
        kind: kind,
        title: title,
        defaults: _appearanceDefaults,
        onInsertQuickPhrase: (id) => ChatQuickPhraseDraftActions.insert(
          model: model,
          token: token,
          controller: _draft,
          phraseId: id,
        ),
      ),
    );
  }

  void _openSessionPlugins({String? requiredPluginId}) {
    final model = _model;
    if (model == null) {
      widget.onOpenPlugins?.call();
      return;
    }
    final packages = widget.pluginPackageRepository;
    if (packages == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openPlugins(
        context: context,
        model: model,
        repository: packages,
        defaults: _appearanceDefaults,
        pluginRegistry: () => _nativePluginHost?.registry,
        requiredPluginId: requiredPluginId,
      ),
    );
  }

  void _onDraftChanged() {
    if (!_syncingDraft) _model?.setDraft(_draft.text);
  }

  Future<void> _editMessage(ChatMessagePart part, String? turnId) async {
    final model = _model;
    final edit = model?.captureMessageEdit(part, turnId);
    if (model == null || edit == null) return;
    final appearance = model.currentSession!.appearanceOverrides;
    final defaults = _appearanceDefaults;
    final result = await showDialog<ChatMessageEditResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ChatAppearanceScope(
        overrides: appearance,
        defaults: defaults,
        child: ChatMessageEditor(
          edit: edit,
          onSave: (text) => model.saveMessageEdit(edit, text),
        ),
      ),
    );
    if (!mounted || result != ChatMessageEditResult.saved) return;
    if (part == ChatMessagePart.user &&
        turnId != null &&
        model.currentSession?.turns.lastOrNull?.id == turnId) {
      if (model.canRegenerate) {
        model.regenerateLast();
      } else if (model.retryableTurn?.id == turnId) {
        model.retryLast();
      }
    }
  }

  Future<void> _toggleBookmark(
    ChatMessageTarget target,
    ChatBookmark bookmark,
  ) async {
    final model = _model;
    final bookmarks = _bookmarks;
    if (model == null ||
        bookmarks == null ||
        !model.isMessageCurrent(target) ||
        !bookmarks.canChange ||
        !bookmark.existsIn(model.currentSession)) {
      return;
    }
    await bookmarks.set(bookmark, added: !bookmarks.contains(bookmark));
    if (!mounted ||
        !model.isSettingsCurrent(target.session) ||
        bookmarks.error == null) {
      return;
    }
    showNyxNotice(
      context,
      bookmarks.error!,
      actionLabel: '书签',
      onAction: _openBookmarks,
      isError: true,
    );
  }

  Future<void> _openBookmarks() async {
    final model = _model;
    final bookmarks = _bookmarks;
    final token = model?.captureSettings();
    if (model == null || bookmarks == null || token == null) return;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => ChatBookmarksSheet(
          model: bookmarks,
          isCurrent: model.isSettingsCurrent(token),
          onNavigate: (bookmark) {
            if (!model.isSettingsCurrent(token) ||
                !bookmark.existsIn(model.currentSession) ||
                !bookmarks.navigate(bookmark)) {
              return;
            }
            setState(() => _searchOpen = false);
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  void _onModelChanged() {
    if (!mounted) return;
    final model = _model;
    if (model == null) return;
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
    if (_batchSelecting &&
        (sessionId != _batchSessionId || model.busy)) {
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
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_presetChanges?.cancel());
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

  Widget _withNativeScriptButtons(Widget panels) {
    final host = _nativePluginHost;
    return StreamBuilder<void>(
      stream: host?.scriptButtonChanges,
      builder: (_, _) {
        final buttons = <Widget>[];
        if (_ready && host != null && host.isCurrent) {
          for (final entry in host.scriptButtons.entries) {
            final plugin = host.registry.contextFor(entry.key);
            if (plugin == null) continue;
            for (final button in entry.value) {
              if (button['visible'] != true) continue;
              final name = button['name']! as String;
              buttons.add(
                OutlinedButton(
                  key: ValueKey(('plugin-script-button', entry.key, name)),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () async {
                    if (!mounted ||
                        !identical(_nativePluginHost, host) ||
                        !host.isCurrent ||
                        !_ready ||
                        _model?.isCurrentSessionDeleting == true ||
                        !identical(
                          host.registry.contextFor(entry.key),
                          plugin,
                        )) {
                      return;
                    }
                    try {
                      await host.pressButton(plugin, name);
                    } on Object {
                      if (mounted &&
                          identical(_nativePluginHost, host) &&
                          host.isCurrent &&
                          identical(
                            host.registry.contextFor(entry.key),
                            plugin,
                          )) {
                        showNyxNotice(context, '按钮操作未完成，请重试', isError: true);
                      }
                    }
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              );
            }
          }
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (buttons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: SingleChildScrollView(
                  key: const ValueKey('plugin-script-buttons'),
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: buttons),
                ),
              ),
            KeyedSubtree(
              key: const ValueKey('chat-plugin-composer-panels'),
              child: panels,
            ),
          ],
        );
      },
    );
  }

  void _clearNativeRuntimeChanges() {
    unawaited(_nativeRuntimeChanges?.cancel());
    _nativeRuntimeChanges = null;
    _missingCardRuntime = null;
  }

  void _syncPluginExecutionController() {
    final model = _model;
    final packages = widget.pluginPackageRepository;
    final states = widget.pluginStateRepository;
    if (model == null || packages == null || states == null) {
      _pluginExecutionController?.dispose();
      _pluginExecutionController = null;
      return;
    }
    final existing = _pluginExecutionController;
    if (existing == null) {
      _pluginExecutionController = ChatPluginExecutionController(
        model: model,
        packages: packages,
        states: states,
        draft: _draft,
        nativeHost: _nativePluginHost,
      );
    } else {
      existing.updateDependencies(
        packages: packages,
        states: states,
        draft: _draft,
        nativeHost: _nativePluginHost,
      );
    }
  }

  ChatNativePluginHost? _syncNativePluginHost({
    bool forceRecreate = false,
    ChatSession? expectedSession,
    List<ChatNativePluginRegistration>? pluginSnapshot,
    int rehostAttempt = 0,
  }) {
    if (_rebuildingNativePluginHost) return _nativePluginHost;
    final model = _model;
    final session = model?.currentSession;
    final sessionId = session?.id;
    final states = widget.pluginStateRepository;
    final tables = widget.tableRepository;
    final old = _nativePluginHost;
    if (expectedSession != null && !identical(session, expectedSession)) {
      return null;
    }
    if (model != null && pluginSnapshot == null) {
      _sessionContribution?.synchronize();
    }
    if (model == null ||
        sessionId == null ||
        states == null ||
        !_ready ||
        model.captureSettings() == null) {
      if (expectedSession != null) return null;
      _clearNativeRuntimeChanges();
      old?.dispose();
      _nativePluginHost = null;
      _sdkCardSurfaceRuntime.updateHost(null);
      _syncPluginExecutionController();
      return null;
    }
    final plugins =
        pluginSnapshot ??
        <ChatNativePluginRegistration>[
          ...?widget.nativePlugins?.call(sessionId),
          ...?_sessionContribution?.registrations,
        ];
    final byId = <String, ChatNativePluginRegistration>{
      for (final registration in plugins)
        registration.release.manifest.id: registration,
    };
    final hostPlugins =
        pluginSnapshot ?? byId.values.toList(growable: false);
    if (!forceRecreate &&
        old != null &&
        old.sessionId == sessionId &&
        old.isCurrent &&
        listEquals(old.plugins, hostPlugins)) {
      _sdkCardSurfaceRuntime.updateHost(old);
      _syncPluginExecutionController();
      return old;
    }
    _rebuildingNativePluginHost = true;
    try {
      _clearNativeRuntimeChanges();
      _nativePluginHost = null;
      _sdkCardSurfaceRuntime.updateHost(null);
      old?.dispose();
      if (!identical(model.currentSession, session) ||
          model.sessionId != sessionId) {
        _syncPluginExecutionController();
        return null;
      }
      late final ChatNativePluginHost host;
      host = ChatNativePluginHost(
        model: model,
        sessionId: sessionId,
        states: states,
        tables: () => tables,
        context: () => context,
        packages: widget.pluginPackageRepository,
        characters: widget.characterRepository,
        connections: widget.connectionRepository!,
        display: _display,
        regexMatcher: widget.regexMatcher,
        plugins: hostPlugins,
        networkTransport: widget.pluginNetworkTransport,
        interactionService: _pluginInteractions,
        conversationScopeOwnerFactory: widget.conversationScopeOwnerFactory,
        isCurrent: () =>
            mounted && identical(_nativePluginHost, host) && _ready,
      );
      _nativePluginHost = host;
      _sdkCardSurfaceRuntime.updateHost(host);
      _syncPluginExecutionController();
      _nativeRuntimeChanges = host.registry.changes.listen((_) {
        if (!mounted ||
            !identical(_nativePluginHost, host) ||
            !host.isCurrent) {
          return;
        }
        setState(() {});
        unawaited(
          _attachCardRuntime(host, session!).catchError((Object _) {
            // 启用、替换与撤销可使旧 attach 失效；下次登记变化由新租约重试。
          }),
        );
      });
      unawaited(
        _startNativePluginHost(
          host,
          session!,
          rehostAttempt: rehostAttempt,
        ),
      );
      return host;
    } finally {
      _rebuildingNativePluginHost = false;
    }
  }

  /// 启动失败时替换宿主，确保插件激活使用全新的回调租约。
  Future<void> _startNativePluginHost(
    ChatNativePluginHost host,
    ChatSession session, {
    int rehostAttempt = 0,
  }) async {
    bool current() =>
        mounted && identical(_nativePluginHost, host) && host.isCurrent;
    if (!current()) return;
    try {
      await host.start();
      if (!current()) return;
      await _attachCardRuntime(host, session);
    } on Object catch (error) {
      if (!mounted ||
          !identical(_nativePluginHost, host) ||
          !host.isCurrent) {
        return;
      }
      if (rehostAttempt >= 2) {
        _appendNativePluginRehostDebug(
          attempt: rehostAttempt + 1,
          reason: error.toString(),
          previousHost: host,
          currentHost: host,
        );
        showNyxNotice(context, '无法启动原生插件，请重新打开会话', isError: true);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted ||
          !identical(_nativePluginHost, host) ||
          !host.isCurrent) {
        return;
      }
      ChatNativePluginHost? replacement;
      try {
        replacement = _syncNativePluginHost(
          forceRecreate: true,
          expectedSession: session,
          pluginSnapshot: host.plugins,
          rehostAttempt: rehostAttempt + 1,
        );
      } on Object catch (rehostError) {
        _syncPluginExecutionController();
        _appendNativePluginRehostDebug(
          attempt: rehostAttempt + 1,
          reason: '${error.toString()}; rehost failed: ${rehostError.toString()}',
          previousHost: host,
          currentHost: _nativePluginHost,
        );
        if (mounted && _ready) {
          showNyxNotice(context, '无法启动原生插件，请重新打开会话', isError: true);
        }
        return;
      }
      if (replacement == null) {
        if (mounted &&
            _ready &&
            identical(_model?.currentSession, session) &&
            _model?.sessionId == session.id) {
          _appendNativePluginRehostDebug(
            attempt: rehostAttempt + 1,
            reason: error.toString(),
            previousHost: host,
            currentHost: _nativePluginHost,
          );
          showNyxNotice(context, '无法启动原生插件，请重新打开会话', isError: true);
        }
        return;
      }
      _appendNativePluginRehostDebug(
        attempt: rehostAttempt + 1,
        reason: error.toString(),
        previousHost: host,
        currentHost: replacement,
      );
    }
  }

  void _appendNativePluginRehostDebug({
    required int attempt,
    required String reason,
    required ChatNativePluginHost previousHost,
    required ChatNativePluginHost? currentHost,
  }) {
    if (!kDebugMode) return;
    final line =
        '${jsonEncode(<String, Object?>{
          'attempt': attempt,
          'reason': reason,
          'hostIdentity': {
            'previous': identityHashCode(previousHost),
            'current': currentHost == null
                ? null
                : identityHashCode(currentHost),
            'changed':
                currentHost != null && !identical(previousHost, currentHost),
          },
        })}\n';
    _nativePluginRehostDebugWrites = _nativePluginRehostDebugWrites.then((
      _,
    ) async {
      try {
        final directory = await getApplicationDocumentsDirectory();
        await File(
          '${directory.path}/nyx-plugin-rehost-debug.json',
        ).writeAsString(line, mode: FileMode.append, flush: true);
      } on Object {
        // 调试日志写入失败不影响宿主重试。
      }
    });
  }

  /// 卡片标签 `requires:<插件 ID>` 或运行协议决定接管插件；插件未启用时提示用户启用。
  Future<void> _attachCardRuntime(
    ChatNativePluginHost host,
    ChatSession session,
  ) async {
    final request = chatCardRuntimeRequest(session);
    var missing = await host.attachCardRuntime(request);
    if (missing != null) {
      final activation = _pluginExecutionController?.pendingActivation(missing);
      if (activation != null) {
        await activation;
        if (!mounted || !identical(_nativePluginHost, host) || !host.isCurrent) {
          return;
        }
        missing = await host.attachCardRuntime(request);
      }
    }
    if (!mounted || !identical(_nativePluginHost, host) || !host.isCurrent) {
      return;
    }
    if (missing == null) {
      _missingCardRuntime = null;
    } else if (_missingCardRuntime != missing) {
      _missingCardRuntime = missing;
      showNyxNotice(
        context,
        '角色卡高级能力暂不可用，基础聊天仍可继续：$missing',
        actionLabel: '启用插件',
        onAction: () => _openSessionPlugins(requiredPluginId: missing),
        isError: true,
        duration: const Duration(days: 1),
      );
    }
  }

  /// 卡片运行时插件提供的会话级端口；插件未接管、未授权或已释放时为 null。
  ChatCardSessionPort? _cardSessionPort() =>
      _cardSurfacesKey.currentState?.sessionPort;

  PluginSandboxCard? _readSandboxCard() {
    final host = _nativePluginHost;
    final session = _model?.currentSession;
    if (!mounted ||
        host == null ||
        !host.isCurrent ||
        session?.id != host.sessionId) {
      return null;
    }
    return (
      cardId: session!.character.id,
      protocol: session.character.runtimeProtocolId,
    );
  }

  void _onPluginSuggestionSelected(
    String text,
    Map<String, Object?> data,
  ) {
    final host = _nativePluginHost;
    if (!mounted ||
        host == null ||
        !host.isCurrent ||
        data['sessionId'] != host.sessionId ||
        !_ready ||
        _model?.isCurrentSessionDeleting == true) {
      return;
    }
    final value = _draft.value;
    if (value.composing.isValid && !value.composing.isCollapsed) return;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    if (start < 0 || end > value.text.length) return;
    final updated = value.text.replaceRange(start, end, text);
    if (updated.length > ChatNativePluginHost.maxDraftLength) {
      showNyxNotice(context, '草稿过长，请先删减内容', isError: true);
      return;
    }
    _draft.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _focusDraftWithCursor(start + text.length);
  }

  ChatSession? _readMessageSourceSession() {
    final host = _nativePluginHost;
    return host != null && host.isCurrent ? _model?.currentSession : null;
  }

  Widget _withNativePluginScope(Widget conversation) {
    final host = _nativePluginHost;
    if (host == null) return conversation;
    return PluginSlotScope(
      registry: host.registry,
      readSandboxCard: _readSandboxCard,
      onSuggestionSelected: _onPluginSuggestionSelected,
      child: ChatMessageSourceScope(
        characterRepository: widget.characterRepository,
        readSession: _readMessageSourceSession,
        child: conversation,
      ),
    );
  }

  void _openSessionRules() {
    final sessionId = _model?.sessionId;
    final repo = widget.ruleRepository;
    if (sessionId == null || repo == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RulesPage(sessionId: sessionId, repository: repo),
      ),
    );
  }

  bool _pickingImage = false;

  Future<void> _pickChatImage() async {
    final model = _model;
    final sessionId = model?.sessionId;
    if (_pickingImage || model == null || sessionId == null || !model.canSend) {
      return;
    }
    if (model.draftImages.length >= ChatImageAttachment.maxPerMessage) {
      showNyxNotice(context, '最多添加 4 张图片', isError: true);
      return;
    }
    final token = model.captureSettings();
    _pickingImage = true;
    try {
      final pick =
          widget.pickImageFile ?? const AndroidLocalDocumentAdapter().pickFile;
      final file = await pick(
        extensions: const ['jpg', 'jpeg', 'png', 'webp'],
        maxBytes: ChatImageAttachment.maxSourceBytes,
      );
      if (file == null ||
          !mounted ||
          token == null ||
          !model.isSettingsCurrent(token)) {
        return;
      }
      final image = await widget.imageRepository.prepare(file.bytes);
      if (!mounted || !model.isSettingsCurrent(token)) return;
      if (!model.addDraftImage(image, expectedSessionId: sessionId)) {
        showNyxNotice(context, '暂时无法添加图片，请稍后重试', isError: true);
      }
    } on LocalDocumentTooLarge {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(context, '图片过大', isError: true);
      }
    } on ChatFailure catch (failure) {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(
          context,
          failure.kind == ChatFailureKind.imageTooLarge ? '图片过大' : '图片无法读取',
          isError: true,
        );
      }
    } catch (_) {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(context, '图片无法读取，请重新选择', isError: true);
      }
    } finally {
      _pickingImage = false;
    }
  }

  Future<void> _openComposerActions(BuildContext context) async {
    final model = _model;
    if (model == null) {
      widget.onOpenComposerActions?.call();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => const ChatActionSheet(),
      );
      return;
    }
    final token = model.captureSettings();
    if (token == null) return;
    final defaults = _appearanceDefaults;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    int? pendingFocusCursor;
    void scheduleDraftFocus(int cursor) {
      pendingFocusCursor = cursor;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusDraftWithCursor(cursor),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final current = model.isSettingsCurrent(token);
          return ChatAppearanceScope(
            overrides: current
                ? model.currentSession!.appearanceOverrides
                : initialAppearance,
            defaults: defaults,
            child: current
                ? ChatActionSheet(
                    repository: model.resources,
                    enabledQuickPhraseIds:
                        model.currentSession!.resources.quickPhraseIds,
                    onInsertQuickPhrase: (id) async {
                      final inserted = await ChatQuickPhraseDraftActions.insert(
                        model: model,
                        token: token,
                        controller: _draft,
                        phraseId: id,
                      );
                      if (inserted) {
                        final cursor = _draft.selection.isValid
                            ? _draft.selection.baseOffset
                            : _draft.text.length;
                        scheduleDraftFocus(cursor);
                      }
                      return inserted;
                    },
                    onAttachImage: model.canSend ? _pickChatImage : null,
                    onInsertAction: _ready && !model.isCurrentSessionDeleting
                        ? () =>
                              scheduleDraftFocus(_insertDraftWrapper('*', '*'))
                        : null,
                    onInsertDialogue: _ready && !model.isCurrentSessionDeleting
                        ? () =>
                              scheduleDraftFocus(_insertDraftWrapper('「', '」'))
                        : null,
                    onContinue: model.canContinueLast
                        ? model.continueLast
                        : null,
                    onImpersonate: model.canImpersonate
                        ? model.impersonate
                        : null,
                  )
                : const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('会话已切换'),
                  ),
          );
        },
      ),
    );
    final cursor = pendingFocusCursor;
    if (cursor != null) {
      _focusDraftWithCursor(cursor);
    }
  }

  @override
  Widget build(BuildContext context) {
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
            child: _sessionContribution?.wrapConversation(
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
      return buildConversation((sessionId: null, messageKey: null, card: null));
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
              await File('${dir.path}/nyx-surface-debug.json').writeAsString(
                payload,
                flush: true,
              );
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
    return ChatCompatibilitySurfacePool(
      key: _cardSurfacesKey,
      runtimes: runtimes,
      chat: _cardSessionHost!,
      characters: widget.characterRepository,
      nativeHost: _nativePluginHost,
      display: _display,
      active: !_batchSelecting && !_searchOpen && _bookmarks?.target == null,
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
        child: buildConversation(binding),
      ),
    );
  }

  Widget _buildChat(BuildContext context) {
    final model = _model;
    if (model != null &&
        _nativePluginHost == null &&
        widget.pluginStateRepository != null &&
        model.sessionId != null &&
        _ready &&
        (_lastSyncedSessionId != model.sessionId || _lastSyncedReady != _ready)) {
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
        : ChatMessageStreamState.fromSession(model.currentSession);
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
            if (!(model?.currentSession?.resources.hiddenResourceIds
                    .contains(entry.key) ?? false))
              entry.key: entry.value,
          for (final preset in model?.currentSession?.resources.bodyOverrides
                  ?.presets ?? const <Preset>[])
            if (!(model?.currentSession?.resources.hiddenResourceIds
                    .contains(preset.id) ?? false))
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
        onOpenAppearance: _openSessionAppearance,
        onOpenModelSettings: _openModelPicker,
        onUseGlobalModel: _useGlobalModel,
        onOpenPersona: model == null || widget.personaRepository == null
            ? null
            : _openPersonaPicker,
        onOpenGroup: model == null ? null : _openGroupSettings,
        onOpenPresets: () => _openSessionResource(
          ResourceKind.preset,
          '预设',
          widget.onOpenPresets,
        ),
        onOpenPlugins: _openSessionPlugins,
        onOpenQuickPhrases: () => _openSessionResource(
          ResourceKind.quickPhrase,
          '快捷短语',
          widget.onOpenQuickPhrases,
        ),
        onOpenLorebooks: () => _openSessionResource(
          ResourceKind.worldbook,
          '世界书',
          widget.onOpenLorebooks,
        ),
        onOpenRegex: () =>
            _openSessionResource(ResourceKind.regex, '正则', widget.onOpenRegex),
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
            ChatPageComposerAttachmentScope(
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
                wrapTranscript: (transcript, {required active}) {
                  // 展开编辑器时对话子树已 Offstage，继续保留楼层挂载。
                  return ChatInlineCompatibilityScope(
                    messageKey: binding.messageKey,
                    card: binding.card,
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
                        onHide: () =>
                            _applyBatchVisibility(ChatMessageVisibility.hidden),
                        onFold: () =>
                            _applyBatchVisibility(ChatMessageVisibility.folded),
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
                    onOpenGroupSettings: () => unawaited(_openGroupSettings()),
                    onOpenPluginSettings: _openSessionPlugins,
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
