// 组装三种聊天排版与有界消息兼容面，保留独立输入区、原生滚动和正文操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import 'chat_composer.dart';

import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

import 'chat_dialogue_message.dart';
import 'chat_draft_field.dart';
import 'chat_expanded_draft_editor.dart';
import 'chat_search_transcript.dart';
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
    this.stageBackground,
    this.stageSprite,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.status,
    this.pluginPanel,
    this.bottomOverlay,
    this.wrapTranscript,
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
  int _latestRequest = 0;

  TextEditingController get _draft => widget.draftController ?? _ownedDraft;
  FocusNode get _draftFocus => widget.draftFocusNode ?? _ownedDraftFocus;

  @override
  void initState() {
    super.initState();
    _draftFocus.addListener(_onDraftFocus);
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

  bool _submit(String text) {
    final accepted = widget.onSubmit?.call(text) ?? false;
    if (accepted && mounted) setState(() => _latestRequest++);
    return accepted;
  }

  void _openEditor() {
    if (_expanded || !widget.inputEnabled) return;
    final history = LocalHistoryEntry(onRemove: _editorRemoved);
    _editorHistory = history;
    ModalRoute.of(context)?.addLocalHistoryEntry(history);
    setState(() => _expanded = true);
    if (!_draftFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded && widget.inputEnabled) {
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

  void _sendExpanded() {
    if (!widget.inputEnabled || widget.onStop != null) return;
    final text = _draft.text.trim();
    if (text.isEmpty) return;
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
          () => turn.showContextSheet(context),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editor = ChatDraftField(
      key: _editorKey,
      controller: _draft,
      focusNode: _draftFocus,
      enabled: widget.inputEnabled,
      expanded: _expanded,
    );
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
          ChatExpandedDraftEditor(
            editor: editor,
            controller: _draft,
            onClose: _closeEditor,
            onSend:
                widget.inputEnabled &&
                    (widget.onSubmit != null || widget.onSend != null)
                ? _sendExpanded
                : null,
            onStop: widget.onStop,
            status: widget.status,
          ),
      ],
    );
  }

  Widget _buildTranscript(List<Widget> messages) {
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
    final header = AnimatedOpacity(
      opacity: _immersiveReading ? 0.35 : 1,
      duration: NyxMotion.duration(context, NyxMotion.short),
      curve: Curves.easeOutCubic,
      child: widget.header,
    );
    final transcript = ChatTranscript(
      header: const SizedBox.shrink(),
      emptyState: widget.emptyState,
      status: widget.status,
      latestRequest: _latestRequest,
      messages: messages,
      onImmersiveChanged: (value) {
        if (!mounted || _draftFocus.hasFocus || widget.onStop != null) return;
        if (_immersiveReading != value) {
          setState(() => _immersiveReading = value);
        }
      },
    );
    return Column(
      children: [
        header,
        Expanded(child: transcript),
      ],
    );
  }

  Widget _buildConversation(Widget editor) {
    final turn =
        !widget.searchOpen &&
            widget.bookmarkTarget == null &&
            context.nyx.layoutMode == NyxLayoutMode.galgame &&
            widget.messages.isNotEmpty &&
            widget.messages.last is ChatDialogueMessage
        ? _latestDialogue()
        : null;
    final wrap = widget.wrapTranscript;
    Widget content;
    if (turn != null) {
      final index = _replyIndex(turn);
      content = NyxGalgameStage(
        header: widget.header,
        speaker: turn.speakerLabel,
        speakerAvatar: turn.isUser
            ? PersonaAvatar(name: turn.speakerLabel, size: 40)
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
        isUser: turn.isUser,
        isHidden: turn.isHidden,
        isFolded: turn.isFolded,
        isStreaming: turn.isStreaming,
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
        onMessageActions: () => turn.showContextSheet(context),
        onReveal: turn.onReveal,
        background: widget.stageBackground,
        sprite: widget.stageSprite,
        draft: _draft,
        draftEditor: editor,
        draftFocus: _draftFocus,
        keepReplyOpen: _expanded || _draftFocus.hasFocus,
        onExpandDraft: widget.allowExpand ? _openEditor : null,
        onOpenActions: widget.onOpenActions,
        onSend: widget.onSend,
        onSubmit: widget.onSubmit == null ? null : _submit,
        onStop: widget.onStop,
        inputEnabled: widget.inputEnabled,
        messageId: _turnId(turn),
        status: widget.status,
        statusLabel: turn.statusLabel,
        pluginPanel: widget.pluginPanel,
        bottomOverlay: widget.bottomOverlay,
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
              ?widget.pluginPanel,
              widget.bottomOverlay ??
                  ChatComposer(
                    controller: _draft,
                    editor: editor,
                    onExpand: widget.allowExpand ? _openEditor : null,
                    onOpenActions: widget.onOpenActions,
                    onSend: widget.onSend,
                    onSubmit: widget.onSubmit == null ? null : _submit,
                    onStop: widget.onStop,
                    inputEnabled: widget.inputEnabled,
                  ),
            ],
          ),
          const PluginSlotHost(slot: PluginSlotId.chatOverlay),
        ],
      );
    }
    return wrap == null ? content : wrap(content, active: !_expanded);
  }
}
