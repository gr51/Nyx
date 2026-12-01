// 组装聊天与会话侧栏，将真实消息、离线卡片和临时推理投影接入界面。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/rules/presentation/pages/rules_page.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
import 'package:nyx/features/rules/data/mappers/rule_pack_codec.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';

import '../services/chat_native_plugin_host.dart';
import '../services/nyx_card_native_plugin_adapter.dart';

import '../widgets/chat_plugin_panels.dart';

import '../../domain/models/chat_group.dart';
import 'chat_group_settings_page.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';

import 'package:nyx/features/rules/domain/models/rule_definition.dart';

import '../../domain/services/chat_rule_evaluation.dart';
import '../../domain/variables/global_variable_repository.dart';
import '../view_models/chat_variable_view.dart';
import '../services/chat_message_actions.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/repositories/chat_history_repository.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/repositories/chat_bookmark_repository.dart';
import '../view_models/chat_bookmarks_view_model.dart';
import '../view_models/chat_message_target.dart';
import '../widgets/chat_bookmarks_sheet.dart';
import '../view_models/chat_history_view_model.dart';
import '../widgets/chat_history_controls.dart';
import '../../domain/repositories/chat_transfer_repository.dart';
import '../../domain/repositories/readable_transcript_exporter.dart';
import '../../domain/models/readable_transcript_format.dart';
import '../view_models/chat_transfer_view_model.dart';
import '../widgets/chat_transfer_actions.dart';
import '../widgets/chat_session_stats_dialog.dart';
import '../../domain/services/chat_session_stats.dart';
import '../services/chat_message_presenter.dart';
import '../services/chat_quick_phrase_draft_actions.dart';
import '../services/chat_session_settings_routes.dart';
import '../view_models/chat_display_projection.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_model_selection_view_model.dart';
import '../view_models/chat_conversation_state_view_model.dart';
import '../widgets/chat_appearance_scope.dart';
import '../view_models/chat_view_model.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_input_state.dart';
import '../view_models/chat_providers.dart';
import '../widgets/chat_action_sheet.dart';
import '../widgets/chat_batch_action_bar.dart';
import '../widgets/chat_compatibility_surface.dart';
import '../widgets/chat_script_buttons_bar.dart';
import '../widgets/chat_conversation.dart';
import '../widgets/chat_preferences_scope.dart';
import '../widgets/chat_dialogue_message.dart';
import '../widgets/chat_empty_state.dart';
import '../widgets/chat_greeting_picker.dart';
import '../widgets/chat_header.dart';
import '../widgets/chat_history_drawer.dart';
import '../widgets/chat_group_speaker_bar.dart';
import '../widgets/chat_message_editor.dart';
import '../widgets/chat_session_status.dart';
import '../widgets/chat_session_actions.dart';
import '../widgets/current_session_drawer.dart';
import '../widgets/chat_prompt_preview_sheet.dart';
import '../widgets/chat_image_strip.dart';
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
    this.nativePlugins,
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

  /// 由应用所有者按会话提供已授权的原生入口；返回稳定的注册对象。
  final List<ChatNativePluginRegistration> Function(String sessionId)?
  nativePlugins;
  final VoidCallback Function(BackupWriterLifecycleOwner owner)?
  registerBackupWriter;
  final ChatWorldbookTokenizerProvider tokenizerProvider;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _cardSurfacesKey = GlobalKey<ChatCompatibilitySurfacePoolState>();
  final _historyKey = GlobalKey();
  final _sessionDrawerKey = GlobalKey();
  final _draft = TextEditingController();
  final _draftFocus = FocusNode();

  /// 预设 id 到名称，用于会话侧栏显示当前预设。
  Map<String, String> _presetNames = const {};
  StreamSubscription<void>? _presetChanges;
  ChatNativePluginHost? _nativePluginHost;
  ChatSession? _nativeCardSession;
  CharacterNativeBlueprintRepository? _nativeCardRepository;
  ChatNativePluginRegistration? _nativeCardRegistration;
  Future<NyxCardNativeBlueprint?>? _nativeCardBlueprint;
  int _nativeCardLoad = 0;
  List<NyxCardNativeDiagnostic> _nativeCardDiagnostics = const [];
  String? _nativeCardDiagnosticSessionId;

  void _showNativeCardDiagnosticNotice() {
    if (_nativeCardDiagnostics.isEmpty || !mounted) return;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('NyxCard 诊断'),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final diagnostic in _nativeCardDiagnostics)
                  ListTile(
                    dense: true,
                    title: Text(diagnostic.message),
                    subtitle: Text(diagnostic.path),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  // 固定的首方只读入口；卡片只提供显示声明，不声明插件权限。
  static final _nativeCardHudRelease = NyxPluginRelease(
    manifest: PluginManifestV2(
      id: NyxCardNativePluginAdapter.pluginId,
      name: 'NyxCard 状态栏',
      version: '1.0.0',
      minAppVersion: '1.0.0',
      contributions: PluginContributionManifest(
        slots: const {PluginSlotId.chatStatusHud},
        permissions: const {'variables.read', 'ui.render'},
      ),
    ),
    digest: sha256.convert('nyx:card-native-hud:1.0.0'.codeUnits).toString(),
  );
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
    if (visibility == ChatMessageVisibility.deleted &&
        ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('删除选中的 ${_batchSelectedKeys.length} 条消息？'),
          content: const Text('删除后无法恢复，也不再发送给模型。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final targets = <ChatMessageTarget>[];
    for (final item in _orderedBatchItems(session)) {
      if (!_batchSelectedKeys.contains(_batchKey(item.$1, item.$2))) continue;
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
            (await _readNativeCardBlueprint(session))?.rulePack,
        authorizeNativeCardRules: _authorizeNativeCardRules,
        globalVariables: widget.globalVariableRepository,
        initialCharacter: widget.initialCharacter,
        nativePluginPrompts: () =>
            _nativePluginHost?.activePromptContributions() ?? const [],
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
      );
      _model = _chatScope!.read(chatViewModelProvider(create));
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
    }
    _routeCurrent = current;
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginStateRepository != widget.pluginStateRepository ||
        oldWidget.pluginPackageRepository != widget.pluginPackageRepository ||
        oldWidget.nativePlugins != widget.nativePlugins) {
      _nativePluginHost?.dispose();
      _nativePluginHost = null;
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

  /// 输入区上方固定显示群聊发言者；插件面板保持原有位置与条件。
  Widget? _composerPanel(ChatViewModel? model, bool canChangeModel) {
    final group = model?.currentSession?.group;
    final speakerBar = group == null || model == null
        ? null
        : ChatGroupSpeakerBar(
            group: group,
            speaker: model.currentSession!.groupSpeaker,
            enabled: _ready && canChangeModel && !model.busy,
            onSelect: (id) => unawaited(model.selectGroupSpeaker(id)),
            onOpenSettings: () => unawaited(_openGroupSettings()),
          );
    final panels =
        model != null &&
            _ready &&
            widget.pluginPackageRepository != null &&
            widget.pluginStateRepository != null
        ? ChatPluginPanels(
            model: model,
            packages: widget.pluginPackageRepository!,
            states: widget.pluginStateRepository!,
            draft: _draft,
            onOpenSettings: _openSessionPlugins,
          )
        : null;
    if (speakerBar == null) return panels;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [speakerBar, ?panels],
    );
  }

  Future<void> _openGroupSettings() async {
    final model = _model;
    final token = model?.captureSettings();
    final session = model?.currentSession;
    if (model == null || token == null || session == null) return;
    final initial = session.group ??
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
              builder: (context, _) => MemorySettingsPage(
                repository: model.isSettingsCurrent(token) ? repo : null,
                registerBackupWriter: widget.registerBackupWriter,
                sessionId: token.sessionId,
                sessionTitle: title,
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
                        captureApprovalGuard: tableSource.captureApprovalGuard,
                        sourceChanges: tableSource.sourceChanges,
                        embedded: true,
                      )
                    : null,
                onConfigureModel: () {
                  if (model.isSettingsCurrent(token)) {
                    unawaited(_openModelPicker());
                  }
                },
              ),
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
      ),
    );
  }

  Future<void> _loadPresetNames() async {
    try {
      final catalog = await widget.resourceRepository!.load();
      if (!mounted) return;
      setState(() {
        _presetNames = {
          for (final preset in catalog.presets) preset.id: preset.name,
        };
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

  void _openSessionPlugins() {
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
    await showDialog<void>(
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
    _syncNativePluginHost();
    if (_batchSelecting &&
        (_model!.sessionId != _batchSessionId || _model!.busy)) {
      _batchSelecting = false;
      _batchSessionId = null;
      _batchSelectedKeys.clear();
    }
    _bookmarks?.show(
      _model!.isCurrentSessionDeleting ? null : _model!.currentSession,
    );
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
    _nativeCardLoad++;
    _nativeCardSession = null;
    _nativeCardRepository = null;
    _nativeCardRegistration = null;
    _nativeCardBlueprint = null;
    _nativeCardDiagnostics = const [];
    _nativeCardDiagnosticSessionId = null;
    _nativePluginHost?.dispose();
    _nativePluginHost = null;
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
    unawaited(showChatSessionStats(
      context,
      title: session.character.name,
      stats: ChatSessionStats.of(
        session.messageStream,
        createdAt: session.createdAt,
        now: DateTime.now(),
      ),
    ));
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
    if (!_ready) return;
    await _afterDrawer(() => _model?.openSession(id));
  }

  Future<bool> _authorizeNativeCardRules(
    ChatSession session,
    RulePack pack,
  ) async {
    final model = _model;
    final token = model?.captureSettings();
    if (!mounted ||
        model == null ||
        token == null ||
        !identical(model.currentSession, session))
      return false;
    final digest = sha256
        .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(pack))))
        .toString();
    final grant = ChatPluginGrant(
      id: 'nyx-card-rules',
      digest: digest,
      capabilities: const {'card.rules'},
    );
    if (session.pluginGrants.contains(grant)) {
      return model.isPluginGrantActive(token, grant);
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('启用角色卡规则？'),
        content: const Text('此会话中的角色卡规则可修改会话变量并注入提示词。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('暂不启用'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('启用'),
          ),
        ],
      ),
    );
    if (approved != true ||
        !mounted ||
        !identical(model.currentSession, session) ||
        !model.isSettingsCurrent(token))
      return false;
    try {
      return await model.setPluginGrants(token, [
        ...session.pluginGrants.where((item) => item.id != grant.id),
        grant,
      ], nativeCardRuleAuthorization: true);
    } catch (_) {
      return false;
    }
  }

  Future<NyxCardNativeBlueprint?> _readNativeCardBlueprint(
    ChatSession session,
  ) async {
    if (session.character.format != CharacterCardFormat.nyxCard) return null;
    final Object? repository = widget.characterRepository;
    if (repository is! CharacterNativeBlueprintRepository) return null;
    if (identical(_nativeCardSession, session) &&
        identical(_nativeCardRepository, repository) &&
        _nativeCardBlueprint != null) {
      return _nativeCardBlueprint!;
    }
    return repository.loadNativeBlueprint(session.character.id);
  }

  void _loadNativeCardHud(ChatViewModel model, ChatSession? session) {
    final Object? characters = widget.characterRepository;
    final repository = characters is CharacterNativeBlueprintRepository
        ? characters
        : null;
    if (identical(_nativeCardSession, session) &&
        identical(_nativeCardRepository, repository)) {
      return;
    }
    _nativeCardSession = session;
    _nativeCardRepository = repository;
    _nativeCardRegistration = null;
    _nativeCardBlueprint = null;
    _nativeCardDiagnostics = const [];
    _nativeCardDiagnosticSessionId = null;
    final load = ++_nativeCardLoad;
    if (session == null ||
        repository == null ||
        session.character.format != CharacterCardFormat.nyxCard) {
      return;
    }

    bool isCurrent() =>
        mounted &&
        _nativeCardLoad == load &&
        identical(model.currentSession, session) &&
        model.captureSettings() != null;

    final pending = _readNativeCardBlueprint(session);
    _nativeCardBlueprint = pending;
    unawaited(() async {
      final NyxCardNativeBlueprint? blueprint;
      try {
        blueprint = await pending;
      } on Exception {
        return;
      }
      if (!isCurrent() || blueprint == null) return;
      final diagnostics = blueprint.diagnostics.toList(growable: false);
      if (diagnostics.isNotEmpty) {
        setState(() {
          _nativeCardDiagnostics = diagnostics;
          _nativeCardDiagnosticSessionId = session.id;
        });
      }
      if (blueprint.statusHud.isEmpty) return;
      final registration = NyxCardNativePluginAdapter(blueprint: blueprint)
          .registration(
            release: _nativeCardHudRelease,
            readProjectedState: () =>
                ChatRuleEvaluation.projectedVariables(session),
            changes: model,
            isCurrent: isCurrent,
          );
      setState(() => _nativeCardRegistration = registration);
      _syncNativePluginHost();
    }());
  }

  void _syncNativePluginHost() {
    final model = _model;
    final session = model?.currentSession;
    final sessionId = session?.id;
    final states = widget.pluginStateRepository;
    final tables = widget.tableRepository;
    final old = _nativePluginHost;
    if (model != null) {
      _loadNativeCardHud(
        model,
        _ready && model.captureSettings() != null ? session : null,
      );
    }
    if (model == null ||
        sessionId == null ||
        states == null ||
        tables == null ||
        !_ready ||
        model.captureSettings() == null) {
      old?.dispose();
      _nativePluginHost = null;
      return;
    }
    final plugins = <ChatNativePluginRegistration>[
      for (final registration
          in widget.nativePlugins?.call(sessionId) ??
              const <ChatNativePluginRegistration>[])
        if (registration.release.manifest.id !=
            NyxCardNativePluginAdapter.pluginId)
          registration,
      ?_nativeCardRegistration,
    ];
    if (old != null &&
        old.sessionId == sessionId &&
        old.isCurrent &&
        listEquals(old.plugins, plugins)) {
      return;
    }
    old?.dispose();
    _nativePluginHost = null;
    late final ChatNativePluginHost host;
    host = ChatNativePluginHost(
      model: model,
      sessionId: sessionId,
      states: states,
      tables: () => tables,
      context: () => context,
      packages: widget.pluginPackageRepository,
      characters: widget.characterRepository,
      plugins: plugins,
      includeTableTracker: false,
      isCurrent: () => mounted && identical(_nativePluginHost, host) && _ready,
    );
    _nativePluginHost = host;
    unawaited(
      host.start().then((_) => _attachCardRuntime(host, session!)).catchError((
        Object _,
      ) {
        if (mounted && identical(_nativePluginHost, host) && host.isCurrent) {
          showNyxNotice(context, '无法启动原生插件，请重新打开会话', isError: true);
        }
      }),
    );
  }

  /// 卡片标签 `requires:<插件 ID>` 或运行协议决定接管插件；插件未启用时提示用户启用。
  Future<void> _attachCardRuntime(
    ChatNativePluginHost host,
    ChatSession session,
  ) async {
    final character = session.character;
    const prefix = 'requires:';
    final requires = character.tags
        .where((tag) => tag.startsWith(prefix))
        .map((tag) => tag.substring(prefix.length).trim())
        .firstOrNull;
    final missing = await host.attachCardRuntime(NyxCardRuntimeRequest(
      cardId: character.id,
      protocol: character.runtimeProtocol.name,
      requires: requires,
    ));
    if (missing != null && mounted && identical(_nativePluginHost, host)) {
      showNyxNotice(context, '此角色卡需先启用插件：$missing', isError: true);
    }
  }

  List<({String label, VoidCallback onExport})> _pluginExports() {
    final host = _nativePluginHost;
    if (host == null) return const [];
    return [
      for (final item in host.registry.exporters)
        (
          label: item.value.label,
          onExport: () => unawaited(
            host.runExporter(item.value).catchError((Object _) {
              if (mounted) showNyxNotice(context, '导出失败，请重试', isError: true);
              return false;
            }),
          ),
        ),
    ];
  }

  /// 卡片运行时插件提供的会话级端口；插件未接管、未授权或已释放时为 null。
  ChatCardSessionPort? _cardSessionPort() =>
      _cardSurfacesKey.currentState?.sessionPort;

  /// 脚本按钮栏贴在输入区上方；没有按钮时自身不占位，会话插件面板随后排列。
  Widget? _withScriptButtons(Widget? panel, ChatViewModel? model) {
    final bar = ChatScriptButtonsBar(chat: model, port: _cardSessionPort);
    if (panel == null) return bar;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [bar, panel],
    );
  }

  Widget _withNativePluginScope(Widget conversation) {
    final host = _nativePluginHost;
    if (host == null) return conversation;
    return PluginSlotScope(
      registry: host.registry,
      onSuggestionSelected: (text, data) {
        if (!mounted ||
            !identical(_nativePluginHost, host) ||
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
      },
      child: ChatMessageSourceScope(
        characterRepository: widget.characterRepository,
        readSession: () => host.isCurrent ? _model?.currentSession : null,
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
    if (_pickingImage || model == null || sessionId == null || !model.canSend) return;
    if (model.draftImages.length >= ChatImageAttachment.maxPerMessage) {
      showNyxNotice(context, '最多添加 4 张图片', isError: true);
      return;
    }
    final token = model.captureSettings();
    _pickingImage = true;
    try {
      final pick = widget.pickImageFile ?? const AndroidLocalDocumentAdapter().pickFile;
      final file = await pick(extensions: const ['jpg', 'jpeg', 'png', 'webp'],
        maxBytes: ChatImageAttachment.maxSourceBytes);
      if (file == null || !mounted || token == null || !model.isSettingsCurrent(token)) return;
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
        showNyxNotice(context,
          failure.kind == ChatFailureKind.imageTooLarge ? '图片过大' : '图片无法读取', isError: true);
      }
    } catch (_) {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(context, '图片无法读取，请重新选择', isError: true);
      }
    } finally { _pickingImage = false; }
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
    return ChatAppearanceScope(
      overrides: model.currentSession?.appearanceOverrides,
      defaults: _appearanceDefaults,
      child: ValueListenableBuilder<List<String>>(
        valueListenable: model.nativeRuleNotices,
        builder: (context, notices, child) => Stack(
          children: [
            Builder(builder: _buildChat),
            if (notices.isNotEmpty &&
                model.nativeRuleNoticeSessionId == model.sessionId)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 8,
                left: 16,
                right: 16,
                child: Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(12),
                  child: Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(notices.join(' · ')),
                    ),
                  ),
                ),
              ),
          ],
        ),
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
    final latest = messages.lastOrNull;
    return ChatCompatibilitySurfacePool(
      key: _cardSurfacesKey,
      chat: model,
      characters: widget.characterRepository,
      display: _display,
      active: !_batchSelecting && !_searchOpen && _bookmarks?.target == null,
      inlineLayout: (layout, _nativePluginHost != null),
      inlineMessageFilter:
          layout == NyxLayoutMode.galgame && latest is ChatDialogueMessage
          ? (messageKey) => latest.compatibilityMessageKey == messageKey
          : null,
      storageRepository: widget.cardStorageRepository,
      readVariables: (session, keys) =>
          widget.readCompatibilityVariables?.call(session) ??
          model.readCompatibilityVariables(session, keys),
      builder: (_, binding) => buildConversation(binding),
    );
  }

  Widget _buildChat(BuildContext context) {
    _syncNativePluginHost();
    final model = _model;
    final character = _character;
    final name = (character?.name ?? widget.characterName)?.trim();
    final portraitPath = character?.portraitPath;
    final status = model == null
        ? null
        : ChatSessionStatus(
            model: model,
            onConfigure: _openModelPicker,
            onNewResourceSend: model.sendWithCurrentResources,
            onChooseCharacter: _openCharacters,
          );
    final hasCharacter = name != null && name.isNotEmpty;
    final sessionTitle = _sessionTitle;
    final header = ChatHeader(
      diagnosticCount:
          model != null && _nativeCardDiagnosticSessionId == model.sessionId
          ? _nativeCardDiagnostics.length
          : 0,
      onShowDiagnostics: _showNativeCardDiagnosticNotice,
      title: hasCharacter
          ? name
          : (sessionTitle?.trim().isNotEmpty == true
                ? sessionTitle!
                : widget.title),
      subtitle: model?.currentSession?.group != null
          ? '群聊 · ${model!.currentSession!.group!.members.length} 人 · '
                '${model.currentSession!.groupSpeaker?.name ?? '待选择发言者'}'
          : hasCharacter
          ? '角色对话'
          : '未选择角色',
      portrait: !hasCharacter
          ? null
          : CharacterPortrait(
              name: name,
              width: 36,
              height: 36,
              radius: 18,
              showZoomIcon: false,
              image: portraitPath == null
                  ? null
                  : localImageProvider(portraitPath),
            ),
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
    final conversationState = _conversationState;
    final permissions = conversationState?.permissions;
    final messageStream = conversationState?.messageStream;
    final generationState = conversationState?.generationState;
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
    final page = Scaffold(
      key: _scaffoldKey,
      resizeToAvoidBottomInset: true,
      onDrawerChanged: _drawerChanged,
      onEndDrawerChanged: (open) => _drawerChanged(open, end: true),
      drawer: ChatHistoryDrawer(
        key: _historyKey,
        onOpenCharacters: _openCharacters,
        onOpenStudio: () => unawaited(_afterDrawer(widget.onOpenStudio)),
        onImport: () => unawaited(_afterDrawer(widget.onOpenImport)),
        sessions:
            _history?.visibleSessions(model?.sessions ?? const []) ??
            model?.sessions ??
            const [],
        controls: _history == null
            ? null
            : ChatHistoryControls(
                query: _history!.query,
                archivedView: _history!.archivedView,
                enabled: _ready,
                onQueryChanged: _history!.setQuery,
                onArchivedViewChanged: _history!.setArchivedView,
                loadFailed: _history!.loadFailed,
                saveFailed: _history!.saveFailed,
                onRetry: _history!.load,
              ),
        isPinned: _history?.isPinned,
        emptyMessage: _history?.query.trim().isNotEmpty == true
            ? '没有匹配的对话'
            : _history?.archivedView == true
            ? '没有已归档的对话'
            : '还没有对话',
        selectedSessionId: model?.sessionId,
        loading: model?.loading ?? false,
        loadFailed: model?.loadFailed ?? false,
        hasUnreadableRecords: model?.hasUnreadableRecords ?? false,
        onNewSession: model == null ? null : _newSession,
        onOpenSession: _openSession,
        onRetryLoad: model?.loadSessions,
        onRetrySave: (id) => model?.retrySave(id),
        sessionActions: model == null
            ? null
            : (session) => ChatSessionActions(
                session: session,
                onRename: model.canManageSession(session.id)
                    ? (title) => model.renameSession(session.id, title)
                    : null,
                onDelete: model.canDeleteSession(session.id)
                    ? () => model.deleteSession(session.id)
                    : null,
                pinned: _history?.isPinned(session.id) ?? false,
                archived: _history?.isArchived(session.id) ?? false,
                onTogglePin:
                    _history?.canOrganize == true &&
                        model.canManageSession(session.id)
                    ? () => model.canManageSession(session.id)
                          ? _history!.togglePin(session.id)
                          : Future.value(false)
                    : null,
                onToggleArchive:
                    _history?.canOrganize == true &&
                        model.canManageSession(session.id)
                    ? () => model.canManageSession(session.id)
                          ? _history!.toggleArchive(session.id)
                          : Future.value(false)
                    : null,
              ),
      ),
      endDrawer: CurrentSessionDrawer(
        key: _sessionDrawerKey,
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
        onOpenSessionMemory: model == null || widget.memoryRepository == null
            ? null
            : _openSessionMemory,
        sessionNoteEnabled:
            model?.sessionNote.enabled == true &&
            (model?.sessionNote.text.trim().isNotEmpty ?? false),
        onOpenAppearance: _openSessionAppearance,
        onOpenModelSettings: _openModelPicker,
        onUseGlobalModel: _useGlobalModel,
        onOpenPersona: model == null || widget.personaRepository == null
            ? null
            : _openPersonaPicker,
        onOpenGroup: model == null ? null : _openGroupSettings,
        groupSummary: model?.currentSession?.group == null
            ? '添加群聊成员'
            : '${model!.currentSession!.group!.members.length} 人 · '
                  '${switch (model.currentSession!.group!.turnMode) {
                    ChatGroupTurnMode.roundRobin => '轮转',
                    ChatGroupTurnMode.modelPicks => '模型选人',
                    ChatGroupTurnMode.manual => '手动',
                  }}',
        personaLabel: model?.persona?.name ?? '未设置人设',
        followsDefaultPersona:
            model?.currentSession?.personaId == null ||
            model?.persona?.id != model?.currentSession?.personaId,
        modelLabel:
            _modelChoices?.label(model?.currentSession?.modelTarget) ?? '模型',
        followsGlobalModel: model?.currentSession?.modelTarget == null,
        hasSession: model == null ? character != null : model.sessionId != null,
        canChangeModel: permissions?.canChangeModel ?? true,
        onOpenPresets: () => _openSessionResource(
          ResourceKind.preset,
          '预设',
          widget.onOpenPresets,
        ),
        canUsePlugins: model == null
            ? widget.onOpenPlugins != null
            : widget.pluginPackageRepository != null &&
                  widget.pluginStateRepository != null,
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
        onRestart: model == null ? null : _newSession,
        onOpenStats: model == null ? null : _openStats,
        onPreviewPrompt: model == null ? null : _openPromptPreview,
        canPreviewPrompt: model?.canPreviewPrompt ?? false,
        onOpenTables: model == null || widget.tableRepository == null
            ? null
            : _openSessionTables,
        onOpenRules: model?.sessionId == null || widget.ruleRepository == null
            ? null
            : _openSessionRules,
        presetSummary: switch (model?.currentSession?.resources.presetMode) {
          ChatPresetMode.selected =>
            _presetNames[model?.currentSession?.resources.presetId] ?? '已指定',
          ChatPresetMode.none => '已关闭',
          ChatPresetMode.inherit => '沿用全局',
          null => null,
        },
        worldbookSummary: () {
          final r = model?.currentSession?.resources;
          if (r == null) return null;
          final count =
              r.worldbookIds.length + (r.characterWorldbookId != null ? 1 : 0);
          return count > 0 ? '$count 本' : '未启用';
        }(),
        regexSummary: () {
          final r = model?.currentSession?.resources;
          if (r == null) return null;
          return r.regexRuleIds.isNotEmpty
              ? '${r.regexRuleIds.length} 条'
              : '未启用';
        }(),
        quickPhraseSummary: () {
          final r = model?.currentSession?.resources;
          if (r == null) return null;
          return r.quickPhraseIds.isNotEmpty
              ? '${r.quickPhraseIds.length} 条'
              : '未启用';
        }(),
        bookmarkSummary: _bookmarks == null
            ? null
            : (_bookmarks!.bookmarks.isNotEmpty
                  ? '${_bookmarks!.bookmarks.length} 条'
                  : '暂无'),
        transferActions: _transfer == null
            ? null
            : ChatTransferActions(
                asDrawerTile: true,
                pluginExports: _pluginExports(),
                onImport:
                    _transfer!.available && widget.transferRepository != null
                    ? _transfer!.importChat
                    : null,
                onExportJsonl:
                    _transfer!.available && widget.transferRepository != null
                    ? () => _transfer!.exportChat(
                        () => confirmJsonlExport(context),
                      )
                    : null,
                onExportText:
                    _transfer!.available && widget.transcriptExporter != null
                    ? () => _transfer!.exportReadable(
                        ReadableTranscriptFormat.txt,
                        () => confirmReadableExport(context),
                      )
                    : null,
                onExportMarkdown:
                    _transfer!.available && widget.transcriptExporter != null
                    ? () => _transfer!.exportReadable(
                        ReadableTranscriptFormat.markdown,
                        () => confirmReadableExport(context),
                      )
                    : null,
                error: _transfer!.error,
              ),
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
            ChatImageDraftScope(
              images: model?.draftImages ?? const [],
              onRemove: model?.canSend == true ? model!.removeDraftImage : null,
              repository: widget.imageRepository,
              child: ChatConversation(
              key: ValueKey(model?.sessionId ?? character?.id ?? 'unselected'),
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
              draftController: model == null ? widget.draftController : _draft,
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
                      onRestore: () =>
                          _applyBatchVisibility(ChatMessageVisibility.visible),
                      onDelete: () =>
                          _applyBatchVisibility(ChatMessageVisibility.deleted),
                      onCancel: _clearBatchSelection,
                    )
                  : null,
              pluginPanel: _withScriptButtons(
                _composerPanel(model, permissions?.canChangeModel ?? true),
                model,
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
