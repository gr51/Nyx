// 组装三种聊天排版与有界消息兼容面，保留独立输入区、原生滚动和正文操作。
import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import '../../domain/models/chat_group.dart';
import 'chat_expression_sprite_builder.dart';

import '../../domain/services/chat_tts_service.dart';
import '../view_models/chat_input_state.dart';
import 'chat_composer.dart';
import 'chat_image_strip.dart';
import 'chat_preferences_scope.dart';

import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

import 'chat_dialogue_message.dart';
import 'chat_draft_field.dart';
import 'chat_markdown_body.dart';
import 'chat_expanded_draft_editor.dart';
import 'chat_search_transcript.dart';
import 'chat_speech_scope.dart';
import 'chat_bookmark_transcript.dart';
import '../../domain/models/chat_bookmark.dart';
import 'chat_transcript.dart';
import 'galgame_backlog.dart';
import 'nyx_galgame_stage.dart';

/// Keeps the draft and selected replies when the conversation changes layout.
class ChatConversation extends StatefulWidget {
  const ChatConversation({
    super.key,
    required this.header,
    required this.messages,
    required this.emptyState,
    required this.onOpenActions,
    this.searchOpen = false,
    this.bookmarkTarget,
    this.bookmarkRequest = 0,
    this.onCloseBookmark,
    this.onCloseSearch,
    this.onSearchQueryChanged,
    this.draftController,
    this.draftFocusNode,
    this.inputState,
    this.displayState,
    this.stageBackground,
    this.stageSprite,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.status,
    this.pluginPanel,
    this.bottomOverlay,
    this.wrapTranscript,
    this.transcriptLoading = false,
    this.inputEnabled = true,
    this.allowExpand = false,
  });

  final Widget header;
  final bool searchOpen;
  final ChatBookmark? bookmarkTarget;
  final int bookmarkRequest;
  final VoidCallback? onCloseBookmark;
  final VoidCallback? onCloseSearch;
  final ValueChanged<String>? onSearchQueryChanged;
  final List<Widget> messages;
  final Widget emptyState;
  final VoidCallback onOpenActions;
  final TextEditingController? draftController;
  final FocusNode? draftFocusNode;
  final ValueListenable<ChatInputState>? inputState;
  final ValueListenable<ChatDisplayState>? displayState;
  final ImageProvider? stageBackground;
  final ImageProvider? stageSprite;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final Widget? status;
  final Widget? pluginPanel;
  final Widget? bottomOverlay;

  /// Wraps only the bounded transcript in the bubble and novel layouts.
  final Widget Function(Widget transcript, {required bool active})?
  wrapTranscript;
  final bool transcriptLoading;
  final bool inputEnabled;
  final bool allowExpand;

  @override
  State<ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<ChatConversation> {
  final _ownedDraft = TextEditingController();
  final _selectedReplies = <Object, int>{};
  final _editorKey = GlobalKey();
  final _ownedDraftFocus = FocusNode();
  LocalHistoryEntry? _editorHistory;
  bool _expanded = false;
  bool _immersiveReading = false;
  bool _immersiveModeEnabled = false;
  bool _immersiveHeaderVisible = false;
  bool _confirmingSend = false;
  int _latestRequest = 0;

  TextEditingController get _draft => widget.draftController ?? _ownedDraft;
  FocusNode get _draftFocus => widget.draftFocusNode ?? _ownedDraftFocus;

  @override
  void initState() {
    super.initState();
    _draftFocus.addListener(_onDraftFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = ChatPreferencesScope.immersiveModeOf(context);
    if (enabled != _immersiveModeEnabled) {
      _immersiveModeEnabled = enabled;
      _immersiveHeaderVisible = false;
    }
  }

  void _onDraftFocus() {
    if (_draftFocus.hasFocus && _immersiveReading && mounted) {
      setState(() => _immersiveReading = false);
    }
  }

  @override
  void didUpdateWidget(ChatConversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedReplies.isEmpty) return;
    final turns = <Object, ChatDialogueMessage>{
      for (final turn in widget.messages.whereType<ChatDialogueMessage>())
        _turnId(turn): turn,
    };
    _selectedReplies.removeWhere(
      (id, index) => index >= (turns[id]?.replyCount ?? 0),
    );
  }

  @override
  void dispose() {
    final history = _editorHistory;
    _editorHistory = null;
    if (history != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => history.remove());
    }
    _draftFocus.removeListener(_onDraftFocus);
    _ownedDraftFocus.dispose();
    _ownedDraft.dispose();
    super.dispose();
  }

  bool get _inputEnabled =>
      widget.inputState?.value.inputEnabled ?? widget.inputEnabled;

  bool get _canStop =>
      widget.inputState?.value.canStop ?? (widget.onStop != null);

  bool get _canSend =>
      _inputEnabled && !_canStop && (widget.inputState?.value.canSend ?? true);

  bool _dispatchSubmit(String text) {
    if (widget.onSubmit != null) {
      final accepted = widget.onSubmit!.call(text);
      if (accepted && mounted) setState(() => _latestRequest++);
      return accepted;
    }
    if (widget.onSend != null) {
      widget.onSend!(text);
      _draft.clear();
      return true;
    }
    return false;
  }

  Future<void> _confirmAndDispatch(String text) async {
    if (_confirmingSend || !mounted) return;
    _confirmingSend = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('发送这条消息？'),
          content: Text(
            text.isEmpty ? '发送所选图片' : text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('发送'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted && _canSend) {
        _dispatchSubmit(text);
      }
    } finally {
      _confirmingSend = false;
    }
  }

  bool _submit(String text) {
    if (!_canSend) return false;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeSend) {
      unawaited(_confirmAndDispatch(text));
      return false;
    }
    return _dispatchSubmit(text);
  }

  void _openEditor() {
    if (_expanded || !_inputEnabled) return;
    final history = LocalHistoryEntry(onRemove: _editorRemoved);
    _editorHistory = history;
    ModalRoute.of(context)?.addLocalHistoryEntry(history);
    setState(() => _expanded = true);
    if (!_draftFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded && _inputEnabled) {
          _draftFocus.requestFocus();
        }
      });
    }
  }

  void _editorRemoved() {
    if (_editorHistory == null || !mounted) return;
    _editorHistory = null;
    setState(() => _expanded = false);
  }

  void _closeEditor() {
    final history = _editorHistory;
    _editorHistory = null;
    history?.remove();
    setState(() => _expanded = false);
  }

  void _stop() {
    if (_canStop) widget.onStop?.call();
  }

  void _sendExpanded() {
    if (!_canSend) return;
    final text = _draft.text.trim();
    if (text.isEmpty && !ChatImageDraftScope.hasImages(context)) return;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeSend) {
      unawaited(_confirmAndDispatch(text));
      return;
    }
    if (widget.onSubmit != null) {
      _submit(text);
    } else if (widget.onSend != null) {
      widget.onSend!(text);
      _draft.clear();
    }
  }

  Object _turnId(ChatDialogueMessage turn) => turn.key ?? turn;

  int _replyIndex(ChatDialogueMessage turn) =>
      turn.replyControls?.index ??
      (_selectedReplies[_turnId(turn)] ?? 0).clamp(0, turn.replyCount - 1);

  VoidCallback? _replyStep(ChatDialogueMessage turn, int step) {
    if (turn.replyControls case final controls?) {
      return step < 0 ? controls.previous : controls.next;
    }
    final next = _replyIndex(turn) + step;
    return next < 0 || next >= turn.replyCount
        ? null
        : () => _stepFixtureReply(turn, next);
  }

  void _stepFixtureReply(ChatDialogueMessage turn, int next) {
    setState(() {
      final id = _turnId(turn);
      if (next == 0) {
        _selectedReplies.remove(id);
      } else {
        _selectedReplies[id] = next;
      }
    });
  }

  ChatDialogueMessage? _latestDialogue() {
    for (final message in widget.messages.reversed) {
      if (message is ChatDialogueMessage) return message;
    }
    return null;
  }

  void _openBacklog() {
    showGalgameBacklog(
      context,
      [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          (speaker: turn.speakerLabel, text: turn.textAt(_replyIndex(turn))),
      ],
      onEdit: [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          turn.onEdit,
      ],
      onMessageActions: [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          () => turn.showContextSheet(_menuContext),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editor = ChatInputStateBuilder(
      inputState: widget.inputState,
      builder: (context, controls) => ChatDraftField(
        key: _editorKey,
        controller: _draft,
        focusNode: _draftFocus,
        enabled: controls?.inputEnabled ?? widget.inputEnabled,
        expanded: _expanded,
        autoScrollToEnd: widget.inputState?.value.impersonating == true,
        onSend: widget.onSubmit != null || widget.onSend != null
            ? _sendExpanded
            : null,
      ),
    );
    return ChatSpeechHost(
      conversation: _speechItems,
      macros: () =>
          ChatMessageSourceScope.read(context)?.readSession()?.macros,
      child: Builder(
        builder: (inner) {
          _speechContext = inner;
          return _buildStack(editor);
        },
      ),
    );
  }

  /// 位于朗读作用域之下的上下文；舞台和回看列表从这里打开消息菜单。
  BuildContext? _speechContext;
  BuildContext get _menuContext => _speechContext ?? context;

  // 整段朗读按显示顺序取每条消息当前所选版本。
  List<ChatSpeechItem> _speechItems() {
    final macros = ChatMessageSourceScope.read(context)?.readSession()?.macros;
    return [
      for (final message in widget.messages.whereType<ChatDialogueMessage>())
        ?(message.replyControls == null
                ? message.withReply(_replyIndex(message)) as ChatDialogueMessage
                : message)
            .speechItem(macros),
    ];
  }

  Widget _buildStack(Widget editor) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _expanded,
          child: TickerMode(
            enabled: !_expanded,
            child: FocusTraversalGroup(
              descendantsAreTraversable: !_expanded,
              child: _buildConversation(
                _expanded ? const SizedBox.shrink() : editor,
              ),
            ),
          ),
        ),
        if (_expanded)
          ChatInputStateBuilder(
            inputState: widget.inputState,
            builder: (context, _) => ChatExpandedDraftEditor(
              editor: editor,
              controller: _draft,
              onClose: _closeEditor,
              onSend:
                  _canSend && (widget.onSubmit != null || widget.onSend != null)
                  ? _sendExpanded
                  : null,
              onStop: _canStop && widget.onStop != null ? _stop : null,
              status: widget.status,
            ),
          ),
      ],
    );
  }

  Widget _buildTranscript(List<Widget> messages) {
    final displayState = widget.displayState;
    if (displayState != null) {
      return ValueListenableBuilder<ChatDisplayState>(
        valueListenable: displayState,
        builder: (context, state, _) =>
            _buildTranscriptContent(messages, state),
      );
    }
    return _buildTranscriptContent(messages, null);
  }

  Widget _buildTranscriptContent(
    List<Widget> messages,
    ChatDisplayState? state,
  ) {
    if (widget.searchOpen) {
      return ChatSearchTranscript(
        header: widget.header,
        emptyState: widget.emptyState,
        status: widget.status,
        onClose: widget.onCloseSearch ?? () {},
        onQueryChanged: widget.onSearchQueryChanged,
        messages: messages,
      );
    }
    if (widget.bookmarkTarget case final target?) {
      return ChatBookmarkTranscript(
        header: widget.header,
        messages: messages,
        target: target,
        request: widget.bookmarkRequest,
        onClose: widget.onCloseBookmark ?? () {},
        status: widget.status,
      );
    }
    final immersive = ChatPreferencesScope.immersiveModeOf(context);
    final Widget header;
    if (immersive) {
      header = AnimatedCrossFade(
        firstChild: widget.header,
        secondChild: SizedBox(height: MediaQuery.paddingOf(context).top),
        crossFadeState: _immersiveHeaderVisible
            ? CrossFadeState.showFirst
            : CrossFadeState.showSecond,
        duration: NyxMotion.duration(context, NyxMotion.short),
        sizeCurve: Curves.easeOutCubic,
      );
    } else {
      header = AnimatedOpacity(
        opacity: _immersiveReading ? 0.35 : 1,
        duration: NyxMotion.duration(context, NyxMotion.short),
        curve: Curves.easeOutCubic,
        child: widget.header,
      );
    }
    final transcript = ChatTranscript(
      header: const SizedBox.shrink(),
      emptyState: widget.emptyState,
      status: widget.status,
      latestRequest: _latestRequest,
      messages: messages,
      onImmersiveChanged: (value) {
        if (!mounted || _draftFocus.hasFocus || _canStop) return;
        if (_immersiveReading != value) {
          setState(() => _immersiveReading = value);
        }
      },
      onTapBackground: immersive
          ? () {
              if (mounted) {
                setState(
                  () => _immersiveHeaderVisible = !_immersiveHeaderVisible,
                );
              }
            }
          : null,
      onRevealHeader: immersive
          ? () {
              if (mounted && !_immersiveHeaderVisible) {
                setState(() => _immersiveHeaderVisible = true);
              }
            }
          : null,
    );
    return Column(
      children: [
        header,
        Expanded(
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              transcript,
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !widget.transcriptLoading,
                  child: AnimatedOpacity(
                    opacity: widget.transcriptLoading ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    child: ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 用户发言时舞台沿用最近一条角色回复的表情，而不是回到无表情。
  ChatDialogueMessage _expressionTurn(ChatDialogueMessage shown) {
    if (!shown.isUser) return shown;
    for (final message in widget.messages.reversed) {
      if (message is ChatDialogueMessage &&
          !message.isUser &&
          !message.isHidden &&
          !message.isFolded) {
        return message;
      }
    }
    return shown;
  }

  Widget _expressionStage(
    ChatDialogueMessage shownTurn,
    int shownIndex,
    Widget Function(BuildContext, ImageProvider?) builder,
  ) => Builder(
    builder: (context) {
      final turn = _expressionTurn(shownTurn);
      final replyIndex = identical(turn, shownTurn) ? shownIndex : 0;
      final source = ChatMessageSourceScope.maybeOf(context);
      final session = source?.readSession();
      final stream = session?.messageStream;
      final recordId = turn.sourceRecordId;
      final record = stream == null || recordId == null
          ? null
          : stream.messageAt(stream.indexOfId(recordId));
      final group = session?.group;
      final character = group == null
          ? session?.character
          : group.member(record == null ? null : ChatGroupSpeaker.of(record))?.character;
      final repository = switch (source?.characterRepository) {
        final CharacterExpressionSpriteRepository sprites => sprites,
        _ => null,
      };
      final portrait = character?.portraitPath;
      final raw = record?.mes ?? (replyIndex == 0 || turn.alternatives.isEmpty
          ? turn.body
          : turn.alternatives[replyIndex - 1]);
      return ChatExpressionSpriteBuilder(
        character: character,
        repository: repository,
        text: raw,
        enabled: ChatPreferencesScope.characterExpressionsOf(context) &&
            !turn.isUser && !turn.isHidden && !turn.isFolded,
        isStreaming: turn.isStreaming,
        fallback: widget.stageSprite ??
            (portrait == null ? turn.portrait : localImageProvider(portrait)),
        builder: builder,
      );
    },
  );

  Widget _buildConversation(Widget editor) {
    final turn =
        !widget.searchOpen &&
            widget.bookmarkTarget == null &&
            context.nyx.layoutMode == NyxLayoutMode.galgame
        ? _latestDialogue()
        : null;
    final wrap = widget.wrapTranscript;
    final hud = widget.searchOpen || widget.bookmarkTarget != null
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: SingleChildScrollView(
              primary: false,
              child: PluginSlotHost(slot: PluginSlotId.chatStatusHud),
            ),
          );
    final confirmSend = ChatPreferencesScope.confirmationsOf(
      context,
    ).confirmBeforeSend;
    final immersive = ChatPreferencesScope.immersiveModeOf(context);
    Widget content;
    if (turn != null) {
      final index = _replyIndex(turn);
      final pluginRegistry = PluginSlotScope.maybeOf(context)?.registry;
      Widget buildGalgame(
        BuildContext context,
        ImageProvider? expressionSprite,
        NyxPluginStageScene? stageOverride,
      ) {
        final effectiveSprite = stageOverride?.spriteBytes != null
            ? MemoryImage(stageOverride!.spriteBytes!)
            : expressionSprite;
        final effectiveBackground = stageOverride?.backgroundBytes != null
            ? MemoryImage(stageOverride!.backgroundBytes!)
            : widget.stageBackground;
        return ChatInputStateBuilder(
          inputState: widget.inputState,
          builder: (context, _) => NyxGalgameStage(
            header: widget.header,
            immersive: immersive,
            headerVisible: !immersive || _immersiveHeaderVisible,
            onToggleHeader: immersive
                ? () => setState(
                    () => _immersiveHeaderVisible = !_immersiveHeaderVisible,
                  )
                : null,
            speaker: turn.speakerLabel,
            speakerAvatar: turn.isUser
                ? PersonaAvatar(
                    name: turn.speakerLabel,
                    size: 40,
                    avatarId: ChatMessageSourceScope.personaAvatarIdOf(context),
                  )
                : CharacterPortrait(
                    name: turn.speakerLabel,
                    image: turn.portrait,
                    width: 40,
                    height: 40,
                    radius: 20,
                    canOpen: false,
                    showZoomIcon: false,
                  ),
            text: turn.textAt(index),
            compatibilityMessageKey: turn.compatibilityMessageKey,
            pluginContext: turn.buildPluginContext(context),
            isUser: turn.isUser,
            isHidden: turn.isHidden,
            isFolded: turn.isFolded,
            isStreaming: turn.isStreaming,
            nonStreaming: turn.nonStreaming,
            reasoning:
                turn.isUser || !turn.isStreaming || turn.isHidden || turn.isFolded
                ? null
                : turn.reasoning,
            replyIndex: index,
            replyCount: turn.replyCount,
            onPreviousReply: _replyStep(turn, -1),
            onNextReply: _replyStep(turn, 1),
            greetingControls: turn.greetingControls,
            onOpenBacklog: _openBacklog,
            onEdit: turn.onEdit,
            onContinue: turn.onContinue,
            onCopy: turn.onCopy,
            onMessageActions: () => turn.showContextSheet(_menuContext),
            onReveal: turn.onReveal,
            background: effectiveBackground,
            sprite: effectiveSprite,
            draft: _draft,
            draftEditor: editor,
            draftFocus: _draftFocus,
            keepReplyOpen: _expanded || _draftFocus.hasFocus,
            onExpandDraft: widget.allowExpand ? _openEditor : null,
            onOpenActions: widget.onOpenActions,
            onSend: _canSend && !confirmSend ? widget.onSend : null,
            onSubmit:
                _canSend &&
                    (widget.onSubmit != null ||
                        (confirmSend && widget.onSend != null))
                ? _submit
                : null,
            onStop: _canStop && widget.onStop != null ? _stop : null,
            inputEnabled: _inputEnabled,
            messageId: _turnId(turn),
            status: widget.status,
            statusLabel: turn.statusLabel,
            pluginPanel: hud == null
                ? widget.pluginPanel
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [hud, ?widget.pluginPanel],
                  ),
            bottomOverlay: widget.bottomOverlay,
          ),
        );
      }

      content = _expressionStage(
        turn,
        index,
        (context, sprite) => pluginRegistry == null
            ? buildGalgame(context, sprite, null)
            : StreamBuilder<int>(
                stream: pluginRegistry.changes,
                initialData: pluginRegistry.revision,
                builder: (context, _) =>
                    buildGalgame(context, sprite, pluginRegistry.stage),
              ),
      );
    } else {
      final messages = [
        for (final message in widget.messages)
          if (message is ChatDialogueMessage && message.replyControls == null)
            message.withReply(_replyIndex(message))
          else
            message,
      ];
      content = Stack(
        fit: StackFit.expand,
        children: [
          const AppearanceBackdrop(),
          Column(
            children: [
              Expanded(child: _buildTranscript(messages)),
              ?hud,
              ?widget.pluginPanel,
              widget.bottomOverlay ??
                  ChatComposer(
                    controller: _draft,
                    editor: editor,
                    inputState: widget.inputState,
                    onExpand: widget.allowExpand ? _openEditor : null,
                    onOpenActions: widget.onOpenActions,
                    onSend: confirmSend ? null : widget.onSend,
                    onSubmit:
                        widget.onSubmit != null ||
                            (confirmSend && widget.onSend != null)
                        ? _submit
                        : null,
                    onStop: widget.onStop,
                    inputEnabled: widget.inputEnabled,
                  ),
            ],
          ),
          // 页头右上角已有会话侧栏入口；插件会话层与浮层共用同一纵向列，避免相互遮挡。
          PositionedDirectional(
            top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
            end: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                PluginSessionLayers(
                  markdown: (context, text) => ChatMarkdownBody(text),
                ),
                const PluginSlotHost(slot: PluginSlotId.chatOverlay),
              ],
            ),
          ),
        ],
      );
    }
    return wrap == null ? content : wrap(content, active: !_expanded);
  }
}
