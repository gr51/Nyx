// 组装聊天与会话侧栏，将真实消息、离线卡片和临时推理投影接入界面。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/plugin_lifecycle_manager.dart';
import 'package:nyx/core/storage/sqflite_document_store.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/rules/data/repositories/sqlite_rule_repository.dart';
import 'package:nyx/features/rules/presentation/pages/rules_page.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';
import 'package:nyx/features/tavern_kernel/presentation/view_models/kernel_diagnostics_view_model.dart';
import 'package:nyx/features/tavern_kernel/presentation/widgets/kernel_session_mount.dart';
import 'package:nyx/features/tavern_kernel/presentation/widgets/kernel_failure_notice.dart';
import '../../domain/models/chat_runtime_mode.dart';
import '../../domain/repositories/session_runtime_repository.dart';
import '../../domain/services/session_runtime_coordinator.dart';
import '../services/chat_st_runtime_host.dart';
import '../widgets/runtime_mode_switch_sheet.dart';

import '../widgets/chat_plugin_panels.dart';

import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/variables/global_variable_repository.dart';
import '../view_models/chat_variable_view.dart';
import '../services/chat_message_actions.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/repositories/chat_history_repository.dart';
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
import '../services/chat_message_presenter.dart';
import '../services/chat_quick_phrase_draft_actions.dart';
import '../services/chat_session_settings_routes.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_model_selection_view_model.dart';
import '../widgets/chat_appearance_scope.dart';
import '../view_models/chat_view_model.dart';
import '../widgets/chat_action_sheet.dart';
import '../widgets/chat_batch_action_bar.dart';
import '../widgets/chat_compatibility_surface.dart';
import '../widgets/chat_conversation.dart';
import '../widgets/chat_empty_state.dart';
import '../widgets/chat_greeting_picker.dart';
import '../widgets/chat_header.dart';
import '../widgets/chat_history_drawer.dart';
import '../widgets/chat_message_editor.dart';
import '../widgets/chat_session_status.dart';
import '../widgets/chat_session_actions.dart';
import '../widgets/current_session_drawer.dart';
import '../widgets/chat_prompt_preview_sheet.dart';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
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
    this.pluginPackageRepository,
    this.pluginStateRepository,
    this.sessionRuntimeRepository,
    this.runtimePluginLifecycle,
    this.compatibilityRuntime,
    this.kernelDiagnostics,
    this.registerBackupWriter,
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
  final PluginPackageRepository? pluginPackageRepository;
  final PluginSessionStateRepository? pluginStateRepository;
  final SessionRuntimeRepository? sessionRuntimeRepository;
  final PluginLifecycleManager? Function(String sessionId)? runtimePluginLifecycle;
  final ValueListenable<ChatStRuntimeConfiguration>? Function(String sessionId)?
  compatibilityRuntime;
  final KernelDiagnosticsViewModel? kernelDiagnostics;
  final VoidCallback Function(BackupWriterLifecycleOwner owner)?
      registerBackupWriter;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _historyKey = GlobalKey();
  final _draft = TextEditingController();
  final _draftFocus = FocusNode();
  SqliteDocumentStore? _sqliteStore;
  SqliteTableRepository? _tableRepository;
  SqliteRuleRepository? _ruleRepository;
  final _fallbackRuntimeRepository = InMemorySessionRuntimeRepository();
  SessionRuntimeCoordinator? _runtime;
  ChatStRuntimeHost? _stRuntime;
  Future<bool>? _runtimeReady;
  bool _resumeCompatibility = false;
  bool _resumeScheduled = false;
  bool _runtimeSheetOpen = false;
  bool _runtimeRestoring = false;
  bool _runtimeRestoreFailed = false;
  ChatRuntimeMode get _runtimeMode =>
      _runtime?.state.activeMode ?? ChatRuntimeMode.native;
  bool get _nativeChatAvailable =>
      !_runtimeRestoring &&
      !_runtimeRestoreFailed &&
      _runtimeMode == ChatRuntimeMode.native;
  ChatViewModel? _model;
  VoidCallback? _unregisterBackupWriter;
  ChatHistoryViewModel? _history;
  ChatBookmarksViewModel? _bookmarks;
  ChatTransferViewModel? _transfer;
  ChatModelSelectionViewModel? _modelChoices;
  ChatDisplayText? _display;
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
    if (visibility == ChatMessageVisibility.deleted) {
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

  bool _navigatingHistory = false;
  bool _routeCurrent = true;

  CharacterCard? get _character => _model?.character ?? _fixtureCharacter;
  bool get _ready =>
      !(_model?.loading ?? false) && !(_model?.loadFailed ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.connectionRepository != null) {
      _model = ChatViewModel(
        connections: widget.connectionRepository!,
        generation: widget.generationRepository!,
        sessions: widget.sessionRepository!,
        characters: widget.characterRepository,
        resources: widget.resourceRepository,
        regexMatcher: widget.regexMatcher,
        personas: widget.personaRepository,
        memory: widget.memoryRepository,
        globalVariables: widget.globalVariableRepository,
        initialCharacter: widget.initialCharacter,
        canUseNativeRuntime: () => _nativeChatAvailable,
      )..addListener(_onModelChanged);
      _syncRuntimeSession();
      _unregisterBackupWriter = widget.registerBackupWriter?.call(_model!);
      _display = ChatDisplayText(
        resources: widget.resourceRepository,
        matcher: widget.regexMatcher,
      )..addListener(_onChoicesChanged);
      _modelChoices = ChatModelSelectionViewModel(widget.connectionRepository!)
        ..addListener(_onChoicesChanged);
      _draft.addListener(_onDraftChanged);
      if (widget.transferRepository != null || widget.transcriptExporter != null) {
        _transfer = ChatTransferViewModel(chat: _model!, repository: widget.transferRepository,
          readableExporter: widget.transcriptExporter)..addListener(_onChoicesChanged);
      }
      if (widget.bookmarkRepository case final repository?) {
        _bookmarks = ChatBookmarksViewModel(repository)..addListener(_onChoicesChanged);
        _bookmarks!.show(_model!.currentSession);
      }
      if (widget.historyRepository case final repository?) {
        _history = ChatHistoryViewModel(repository: repository, onChanged: _onChoicesChanged);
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
      unawaited(_model?.refreshPersonas());
      unawaited(_model?.refreshActiveVariables());
    }
    _routeCurrent = current;
    _maybeResumeCompatibility();
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    unawaited(ChatSessionSettingsRoutes.openSessionNote(
      context: context, model: model, defaults: _appearanceDefaults,
    ));
  }

  void _openSessionMemory() {
    final model = _model;
    final repo = widget.memoryRepository;
    final token = model?.captureSettings();
    if (model == null || repo == null || token == null) return;
    final session = model.currentSession!;
    final title = session.title;
    final appearance = session.appearanceOverrides;
    final defaults = _appearanceDefaults;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatAppearanceScope(
            overrides: appearance,
            defaults: defaults,
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) => MemorySettingsPage(
                repository: model.isSettingsCurrent(token) ? repo : null,
                sessionId: token.sessionId,
                sessionTitle: title,
                canGenerateSummary: model.canGenerateMemorySummary(token),
                onStartSummary: () => model.startMemorySummary(token),
                onConfigureModel: () {
                  if (model.isSettingsCurrent(token)) {
                    unawaited(_openModelPicker());
                  }
                },
              ),
            ),
          ),
        ),
      ),
    );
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

  void _setTheme(NyxTheme preset) {
    final token = _model?.captureSettings();
    if (token == null) {
      if (_model == null) widget.onSelectTheme?.call(preset);
      return;
    }
    unawaited(
      _model!.setAppearance(
        token,
        ChatAppearanceAdapter.selectPreset(
          _model!.currentSession!.appearanceOverrides,
          _appearanceDefaults,
          preset,
          MediaQuery.platformBrightnessOf(context),
        ),
      ),
    );
  }

  void _setLayout(NyxLayoutMode layout) {
    final token = _model?.captureSettings();
    if (token == null) {
      if (_model == null) widget.onLayoutChanged?.call(layout);
      return;
    }
    unawaited(
      _model!.setAppearance(
        token,
        ChatAppearanceAdapter.setLayout(
          _model!.currentSession!.appearanceOverrides,
          layout,
        ),
      ),
    );
  }

  void _setReadingSize(double size) {
    final token = _model?.captureSettings();
    if (token == null) {
      if (_model == null) widget.onReadingSizeChanged?.call(size);
      return;
    }
    unawaited(
      _model!.setAppearance(
        token,
        ChatAppearanceAdapter.setReadingSize(
          _model!.currentSession!.appearanceOverrides,
          size,
        ),
      ),
    );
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

  Future<void> _toggleBookmark(ChatMessageTarget target, ChatBookmark bookmark) async {
    final model = _model;
    final bookmarks = _bookmarks;
    if (model == null || bookmarks == null || !model.isMessageCurrent(target) ||
        !bookmarks.canChange || !bookmark.existsIn(model.currentSession)) {
      return;
    }
    await bookmarks.set(bookmark, added: !bookmarks.contains(bookmark));
    if (!mounted || !model.isSettingsCurrent(target.session) || bookmarks.error == null) return;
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
    await showModalBottomSheet<void>(context: context, useSafeArea: true,
      showDragHandle: true, isScrollControlled: true,
      builder: (_) => ListenableBuilder(listenable: model, builder: (context, _) => ChatBookmarksSheet(
        model: bookmarks, isCurrent: model.isSettingsCurrent(token), onNavigate: (bookmark) {
          if (!model.isSettingsCurrent(token) || !bookmark.existsIn(model.currentSession) ||
              !bookmarks.navigate(bookmark)) {
            return;
          }
          setState(() => _searchOpen = false);
          Navigator.pop(context);
        })));
  }

  void _onModelChanged() {
    if (!mounted) return;
    _syncRuntimeSession();
    _maybeResumeCompatibility();
    if (_batchSelecting &&
        (_model!.sessionId != _batchSessionId || _model!.busy)) {
      _batchSelecting = false;
      _batchSessionId = null;
      _batchSelectedKeys.clear();
    }
    _bookmarks?.show(_model!.isCurrentSessionDeleting ? null : _model!.currentSession);
    final text = _model!.draft;
    if (_draft.text != text) {
      _syncingDraft = true;
      _draft.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _syncingDraft = false;
    }
    _showConversation();
    setState(() {});
  }

  /// Hands the conversation as it is now to the rules for display.
  void _showConversation() {
    final session = _model?.currentSession;
    _display?.show(
      session == null
          ? const []
          : chatDisplayLines(
              sessionId: session.id,
              opening: session.openingText,
              turns: session.turns,
            ),
      ruleIds: session?.resources.regexRuleIds ?? const [],
      macros: () => session!.macros,
      reasoning: _model?.generatingReasoning,
    );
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
    final runtimeHost = _stRuntime;
    if (runtimeHost != null) unawaited(Future<void>.microtask(runtimeHost.close));
    _unregisterBackupWriter?.call();
    _unregisterBackupWriter = null;
    _model?.removeListener(_onModelChanged);
    // The model captures a final stable snapshot before disposing its listeners.
    _model?.dispose();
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
    unawaited(_tableRepository?.dispose());
    unawaited(_ruleRepository?.dispose());
    unawaited(_sqliteStore?.close());
    super.dispose();
  }

  void _openHistory() {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onOpenHistory?.call();
    _scaffoldKey.currentState?.openDrawer();
  }

  Future<void> _closeHistory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_historyKey.currentContext == null) return;
    _scaffoldKey.currentState?.closeDrawer();
    // onDrawerChanged reports the start, not the end, of Flutter's animation.
    // Wait for the drawer subtree to unmount instead of guessing a duration.
    do {
      await WidgetsBinding.instance.endOfFrame;
    } while (mounted && _historyKey.currentContext != null);
  }

  Future<void> _openCharacters({bool newSession = false}) async {
    if (_navigatingHistory || !_ready) return;
    _navigatingHistory = true;
    try {
      await _closeHistory();
      if (!mounted) return;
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
    } finally {
      _navigatingHistory = false;
    }
  }

  Future<void> _newSession() async {
    if (_navigatingHistory || !_ready) return;
    if (_model?.character == null) {
      await _openCharacters(newSession: true);
      return;
    }
    _navigatingHistory = true;
    try {
      await _closeHistory();
      if (mounted) await _model?.newSession();
    } finally {
      _navigatingHistory = false;
    }
  }

  Future<void> _openSession(String id) async {
    if (_navigatingHistory || !_ready) return;
    _navigatingHistory = true;
    try {
      await _closeHistory();
      if (mounted) _model?.openSession(id);
    } finally {
      _navigatingHistory = false;
    }
  }

  Future<void> _openHistoryDestination(VoidCallback open) async {
    if (_navigatingHistory) return;
    _navigatingHistory = true;
    try {
      await _closeHistory();
      if (mounted) open();
    } finally {
      _navigatingHistory = false;
    }
  }

  SqliteDocumentStore _ensureSqliteStore() =>
      _sqliteStore ??= SqfliteDocumentStore();

  SqliteTableRepository _ensureTableRepository() =>
      _tableRepository ??= SqliteTableRepository(store: _ensureSqliteStore());

  SqliteRuleRepository _ensureRuleRepository() =>
      _ruleRepository ??= SqliteRuleRepository(store: _ensureSqliteStore());

  void _openSessionTables() {
    final sessionId = _model?.sessionId;
    if (sessionId == null) return;
    final repo = _ensureTableRepository();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TablesPage(
          repository: repo,
          sessionId: sessionId,
        ),
      ),
    );
  }

  void _openSessionRules() {
    final sessionId = _model?.sessionId;
    if (sessionId == null) return;
    final repo = _ensureRuleRepository();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RulesPage(
          sessionId: sessionId,
          repository: repo,
        ),
      ),
    );
  }

  void _syncRuntimeSession() {
    final session = _model?.currentSession;
    if (session?.id == _runtime?.sessionId) return;
    final oldHost = _stRuntime;
    if (oldHost != null) unawaited(oldHost.close());
    _runtimeReady = null;
    _resumeCompatibility = false;
    _runtimeRestoring = false;
    _runtimeRestoreFailed = false;
    if (session == null) {
      _runtime = null;
      _stRuntime = null;
      return;
    }

    final host = ChatStRuntimeHost(
      configuration: widget.compatibilityRuntime?.call(session.id),
    );
    _stRuntime = host;
    final runtime = SessionRuntimeCoordinator(
      sessionId: session.id,
      repository: widget.sessionRuntimeRepository ?? _fallbackRuntimeRepository,
      pluginLifecycle: widget.runtimePluginLifecycle?.call(session.id),
      nativePluginIds: () => session.pluginGrants.map((grant) => grant.id),
      enabledStExtensionIds: host.initialEnabledExtensions,
      hasCardScripts: session.character.hasEmbeddedScripts,
    );
    _runtime = runtime;
    _runtimeReady = _restoreRuntime(runtime);
  }

  Future<bool> _restoreRuntime(SessionRuntimeCoordinator runtime) async {
    _runtimeRestoring = true;
    var restored = false;
    try {
      await runtime.restore();
      restored = true;
      return true;
    } catch (_) {
      return false;
    } finally {
      if (mounted && identical(runtime, _runtime)) {
        setState(() {
          _runtimeRestoring = false;
          _runtimeRestoreFailed = !restored;
          _resumeCompatibility = restored &&
              runtime.state.activeMode == ChatRuntimeMode.compatibility;
        });
        _maybeResumeCompatibility();
      }
    }
  }

  void _maybeResumeCompatibility() {
    if (!_resumeCompatibility ||
        _resumeScheduled ||
        _runtimeSheetOpen ||
        !_routeCurrent ||
        _model?.canSwitchRuntime != true) {
      return;
    }
    _resumeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeScheduled = false;
      final runtime = _runtime;
      final host = _stRuntime;
      if (!mounted ||
          !_resumeCompatibility ||
          _runtimeSheetOpen ||
          ModalRoute.isCurrentOf(context) == false ||
          _model?.canSwitchRuntime != true ||
          runtime == null ||
          host == null) {
        return;
      }
      _resumeCompatibility = false;
      unawaited(_reopenCompatibility(runtime, host, restoring: true));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _reopenCompatibility(
    SessionRuntimeCoordinator runtime,
    ChatStRuntimeHost host, {
    bool restoring = false,
  }) async {
    try {
      await host.open(
        Navigator.of(context),
        runtime,
        runtime.state,
        runtime.compatibilitySnapshot,
        restoring: restoring,
      );
    } catch (_) {
      if (mounted && identical(runtime, _runtime)) {
        showNyxNotice(context, '无法打开酒馆兼容页，请重试。', isError: true);
      }
    }
  }

  Future<void> _openRuntimeModeSheet() async {
    final model = _model;
    final runtime = _runtime;
    final host = _stRuntime;
    if (model == null ||
        model.sessionId == null ||
        runtime == null ||
        host == null ||
        _runtimeSheetOpen) {
      return;
    }
    bool current() =>
        mounted &&
        identical(runtime, _runtime) &&
        model.sessionId == runtime.sessionId;
    _runtimeSheetOpen = true;
    try {
      if (_runtimeRestoreFailed) _runtimeReady = _restoreRuntime(runtime);
      final restored = await _runtimeReady;
      if (!current()) return;
      if (restored != true) {
        showNyxNotice(context, '无法读取会话运行模式，请重试。', isError: true);
        return;
      }
      final token = model.captureSettings();
      if (token == null) return;
      final state = runtime.state;
      final recommendation = runtime.recommend(
        hasCardScripts: model.character?.hasEmbeddedScripts ?? false,
      );
      final target = await showModalBottomSheet<ChatRuntimeMode>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => ListenableBuilder(
          listenable: model,
          builder: (_, _) => RuntimeModeSwitchSheet(
            currentMode: state.activeMode,
            recommendation: recommendation,
            pausedStExtensions: state.pausedStExtensionIds,
            isGenerating:
                !current() || !model.canSwitchRuntime || host.isGenerating,
            onSelectMode: (target) => Navigator.of(sheetContext).pop(target),
          ),
        ),
      );
      if (!current() || target == null || !model.isSettingsCurrent(token)) return;
      _resumeCompatibility = false;
      if (target == state.activeMode) {
        if (target == ChatRuntimeMode.compatibility &&
            model.canSwitchRuntime &&
            !host.isGenerating) {
          await _reopenCompatibility(runtime, host);
        }
        return;
      }
      if (target == ChatRuntimeMode.compatibility && !host.hasInstalledBundle) {
        showNyxNotice(context, '请先安装酒馆兼容包。', isError: true);
        return;
      }

      final navigator = Navigator.of(context);
      final result = await model.withRuntimeSwitch(
        token,
        (freeze) async {
          try {
            return await runtime.switchTo(
              target,
              confirmed: true,
              isIdle: () => current() && !model.busy && !host.isGenerating,
              freeze: () async {
                await freeze();
                if (state.activeMode == ChatRuntimeMode.compatibility) {
                  await host.setFrozen(true);
                }
              },
              destroy: (source) async {
                if (source.activeMode == ChatRuntimeMode.compatibility) {
                  await host.close();
                }
              },
              rebuild: (next, snapshot) async {
                if (!current() || !navigator.mounted) {
                  throw StateError('会话已切换');
                }
                if (next.activeMode == ChatRuntimeMode.compatibility) {
                  await host.open(
                    navigator,
                    runtime,
                    next,
                    snapshot,
                    requireRunning: next.sessionRevision != state.sessionRevision,
                  );
                }
              },
            );
          } finally {
            await host.setFrozen(false);
          }
        },
      );
      if (!current()) return;
      setState(() {});
      if (result?.succeeded != true) {
        showNyxNotice(
          context,
          result == null
              ? '请等当前会话空闲后再切换。'
              : '无法切换运行模式，仍保留原模式。',
          isError: true,
        );
      }
    } finally {
      _runtimeSheetOpen = false;
      if (mounted) _maybeResumeCompatibility();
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
    final conversation = ChatAppearanceScope(
      overrides: model.currentSession?.appearanceOverrides,
      defaults: _appearanceDefaults,
      child: Builder(builder: _buildChat),
    );
    final resources = widget.resourceRepository;
    final characters = widget.characterRepository;
    final personas = widget.personaRepository;
    if (resources == null || characters == null || personas == null) {
      return conversation;
    }
    return KernelSessionMount(
      chat: model,
      active: ModalRoute.isCurrentOf(context) ?? true,
      catalog: resources,
      characters: characters,
      personas: personas,
      diagnostics: widget.kernelDiagnostics,
      child: conversation,
    );
  }

  Widget _buildChat(BuildContext context) {
    final model = _model;
    final character = _character;
    final name = (character?.name ?? widget.characterName)?.trim();
    final portraitPath = character?.portraitPath;
    final status = model == null
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChatSessionStatus(
                model: model,
                onConfigure: _openModelPicker,
                onNewResourceSend: model.sendWithCurrentResources,
                onChooseCharacter: _openCharacters,
              ),
              if (widget.kernelDiagnostics case final diagnostics?)
                KernelFailureNotice(model: diagnostics),
            ],
          );
    final hasCharacter = name != null && name.isNotEmpty;
    final header = ChatHeader(
      title: hasCharacter ? name : widget.title,
      subtitle: hasCharacter ? '角色对话' : '未选择角色',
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
        widget.onOpenSessionContext?.call();
        unawaited(_modelChoices?.load() ?? Future<void>.value());
        unawaited(_model?.refreshPersonas());
        _scaffoldKey.currentState?.openEndDrawer();
      },
    );
    final openingIndex = model?.currentSession?.openingIndex ?? -1;
    final openingCount = model?.currentSession?.openingChoices.length ?? 0;
    final conversationHeader = model?.canChangeOpening == true
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              header,
              ChatGreetingButton(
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
              ),
            ],
          )
        : header;
    return Scaffold(
      key: _scaffoldKey,
      resizeToAvoidBottomInset: true,
      drawer: ChatHistoryDrawer(
        key: _historyKey,
        onOpenCharacters: _openCharacters,
        onOpenStudio: () => _openHistoryDestination(widget.onOpenStudio),
        onImport: () => _openHistoryDestination(widget.onOpenImport),
        sessions: _history?.visibleSessions(model?.sessions ?? const []) ?? model?.sessions ?? const [],
        controls: _history == null ? null : ChatHistoryControls(
          query: _history!.query, archivedView: _history!.archivedView, enabled: _ready,
          onQueryChanged: _history!.setQuery, onArchivedViewChanged: _history!.setArchivedView,
          loadFailed: _history!.loadFailed, saveFailed: _history!.saveFailed,
          onRetry: _history!.load),
        isPinned: _history?.isPinned,
        emptyMessage: _history?.query.trim().isNotEmpty == true ? '没有匹配的对话'
            : _history?.archivedView == true ? '没有已归档的对话' : '还没有对话',
        selectedSessionId: model?.sessionId,
        loading: model?.loading ?? false,
        loadFailed: model?.loadFailed ?? false,
        hasUnreadableRecords: model?.hasUnreadableRecords ?? false,
        onNewSession: model == null ? null : _newSession,
        onOpenSession: _openSession,
        onRetryLoad: model?.loadSessions,
        onRetrySave: (id) => model?.retrySave(id),
        sessionActions: model == null ? null : (session) => ChatSessionActions(
          session: session,
          onRename: model.canManageSession(session.id)
              ? (title) => model.renameSession(session.id, title) : null,
          onDelete: model.canDeleteSession(session.id)
              ? () => model.deleteSession(session.id) : null,
          pinned: _history?.isPinned(session.id) ?? false,
          archived: _history?.isArchived(session.id) ?? false,
          onTogglePin: _history?.canOrganize == true && model.canManageSession(session.id)
              ? () => model.canManageSession(session.id)
                  ? _history!.togglePin(session.id) : Future.value(false) : null,
          onToggleArchive: _history?.canOrganize == true && model.canManageSession(session.id)
              ? () => model.canManageSession(session.id)
                  ? _history!.toggleArchive(session.id) : Future.value(false) : null,
        ),
      ),
      endDrawer: CurrentSessionDrawer(
        onOpenBookmarks: _bookmarks == null ? null : _openBookmarks,
        onOpenSampling: model == null ? null : () => ChatSessionSettingsRoutes.openSampling(
          context: context, model: model, defaults: _appearanceDefaults),
        onOpenCharacterOverrides: model == null ? null : () =>
            ChatSessionSettingsRoutes.openCharacterOverrides(context: context, model: model,
              defaults: _appearanceDefaults),
        onOpenSessionNote: model == null ? null : _openSessionNote,
        onOpenSessionMemory:
            model == null || widget.memoryRepository == null
            ? null
            : _openSessionMemory,
        sessionNoteEnabled: model?.sessionNote.enabled == true &&
            (model?.sessionNote.text.trim().isNotEmpty ?? false),
        onOpenAppearance: _openSessionAppearance,
        onSelectTheme: _setTheme,
        onLayoutChanged: _setLayout,
        onReadingSizeChanged: _setReadingSize,
        onOpenModelSettings: _openModelPicker,
        onUseGlobalModel: _useGlobalModel,
        onOpenPersona: model == null || widget.personaRepository == null
            ? null
            : _openPersonaPicker,
        personaLabel: model?.persona?.name ?? '未设置人设',
        followsDefaultPersona:
            model?.currentSession?.personaId == null ||
            model?.persona?.id != model?.currentSession?.personaId,
        modelLabel:
            _modelChoices?.label(model?.currentSession?.modelTarget) ?? '模型',
        followsGlobalModel: model?.currentSession?.modelTarget == null,
        hasSession: model == null ? character != null : model.sessionId != null,
        canChangeModel: model?.canChangeModel ?? true,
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
        onOpenSearch: () => setState(() => _searchOpen = true),
        onPreviewPrompt: model == null ? null : _openPromptPreview,
        canPreviewPrompt: model?.canPreviewPrompt ?? false,
        onOpenTables: model?.sessionId == null ? null : _openSessionTables,
        onOpenRules: model?.sessionId == null ? null : _openSessionRules,
        onOpenRuntimeMode: model == null || _runtime == null
            ? null
            : _openRuntimeModeSheet,
        runtimeModeLabel: _runtimeMode == ChatRuntimeMode.compatibility
            ? '兼容模式 (ST WebView)'
            : '原生模式 (Flutter)',
        presetSummary: switch (model?.currentSession?.resources.presetMode) {
          ChatPresetMode.selected => '已指定',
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
                onImport: _transfer!.available &&
                        widget.transferRepository != null
                    ? _transfer!.importChat
                    : null,
                onExportJsonl: _transfer!.available &&
                        widget.transferRepository != null
                    ? () => _transfer!.exportChat(
                        () => confirmJsonlExport(context),
                      )
                    : null,
                onExportText: _transfer!.available &&
                        widget.transcriptExporter != null
                    ? () => _transfer!.exportReadable(
                        ReadableTranscriptFormat.txt,
                        () => confirmReadableExport(context),
                      )
                    : null,
                onExportMarkdown: _transfer!.available &&
                        widget.transcriptExporter != null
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
        child: ChatConversation(
          key: ValueKey(model?.sessionId ?? character?.id ?? 'unselected'),
          header: conversationHeader,
          searchOpen: _searchOpen,
          bookmarkTarget: _bookmarks?.target,
          bookmarkRequest: _bookmarks?.navigationRequest ?? 0,
          onCloseBookmark: _bookmarks?.closeNavigation,
          onSearchQueryChanged: widget.onSearchQueryChanged,
          onCloseSearch: () => setState(() => _searchOpen = false),
          wrapTranscript: (transcript, {required active}) {
            final current = model?.currentSession;
            if (model == null || current == null) return transcript;
            final showSurface = active &&
                !_batchSelecting &&
                !_searchOpen &&
                _bookmarks?.target == null &&
                context.nyx.layoutMode != NyxLayoutMode.galgame &&
                (ModalRoute.isCurrentOf(context) ?? true);
            return ChatCompatibilitySurface(
              chat: model,
              characters: widget.characterRepository,
              display: _display,
              fallback: transcript,
              active: showSurface && _nativeChatAvailable,
              readVariables: (session, keys) =>
                  widget.readCompatibilityVariables?.call(session) ??
                  model.readCompatibilityVariables(session, keys),
            );
          },
          messages: presentChatMessages(
            character: character,
            opening:
                model?.opening ??
                (character == null
                    ? ''
                    : previewCharacterText(
                        character,
                        character.openingMessage,
                      )),
            turns: model?.turns ?? const [],
            fixtures: model == null ? widget.messages : const [],
            display: _display,
            sessionId: model?.sessionId,
            generatingReasoning: model?.generatingReasoning,
            onCopy: model == null ? null : _copyMessageText,
            onEdit: model?.canEditMessages == true ? _editMessage : null,
            openingVisibility: model?.currentSession?.openingVisibility ?? ChatMessageVisibility.visible,
            actions: model == null ? null : ChatMessageActions(context, model),
            bookmarks: _bookmarks,
            onBookmark: _bookmarks == null ? null : _toggleBookmark,
            batchSelectedKeys: _batchSelecting ? _batchSelectedKeys : const {},
            onSelectToHere: model?.canChangeModel == true
                ? _selectBatchToHere
                : null,
            onToggleBatchSelect: _batchSelecting ? _toggleBatchKey : null,
          ),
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
                ),
          draftController: model == null ? widget.draftController : _draft,
          draftFocusNode: model == null ? null : _draftFocus,
          inputEnabled:
              _nativeChatAvailable &&
              _ready &&
              !(model?.isCurrentSessionDeleting ?? false),
          onOpenActions: () => _openComposerActions(context),
          stageBackground: widget.stageBackground,
          stageSprite: widget.stageSprite,
          onSend: model == null ? widget.onSend : null,
          onSubmit: _nativeChatAvailable && model?.canSend == true
              ? model!.send
              : null,
          onStop: _nativeChatAvailable && model?.busy == true
              ? model!.stop
              : null,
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
          pluginPanel: model != null &&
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
              : null,
        ),
      ),
    );
  }
}
