// 在三种聊天排版间共享草稿与消息，同时传递会话加载期间的输入保护。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'chat_composer.dart';
import 'chat_dialogue_message.dart';
import 'chat_search_transcript.dart';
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
    this.onCloseSearch,
    this.onSearchQueryChanged,
    this.draftController,
    this.stageBackground,
    this.stageSprite,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.status,
    this.inputEnabled = true,
  });

  final Widget header;
  final bool searchOpen;
  final VoidCallback? onCloseSearch;
  final ValueChanged<String>? onSearchQueryChanged;
  final List<Widget> messages;
  final Widget emptyState;
  final VoidCallback onOpenActions;
  final TextEditingController? draftController;
  final ImageProvider? stageBackground;
  final ImageProvider? stageSprite;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final Widget? status;
  final bool inputEnabled;

  @override
  State<ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<ChatConversation> {
  final _ownedDraft = TextEditingController();
  final _selectedReplies = <Object, int>{};
  int _latestRequest = 0;

  TextEditingController get _draft => widget.draftController ?? _ownedDraft;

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
    _ownedDraft.dispose();
    super.dispose();
  }

  bool _submit(String text) {
    final accepted = widget.onSubmit?.call(text) ?? false;
    if (accepted && mounted) setState(() => _latestRequest++);
    return accepted;
  }

  Object _turnId(ChatDialogueMessage turn) => turn.key ?? turn;

  int _replyIndex(ChatDialogueMessage turn) =>
      (_selectedReplies[_turnId(turn)] ?? 0).clamp(0, turn.replyCount - 1);

  void _stepReply(ChatDialogueMessage turn, int step) {
    final next = _replyIndex(turn) + step;
    if (next < 0 || next >= turn.replyCount) return;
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
    final turn =
        !widget.searchOpen && context.nyx.layoutMode == NyxLayoutMode.galgame
        ? _latestDialogue()
        : null;
    if (turn != null) {
      final index = _replyIndex(turn);
      return NyxGalgameStage(
        header: widget.header,
        speaker: turn.speakerLabel,
        text: turn.textAt(index),
        replyIndex: index,
        replyCount: turn.replyCount,
        onPreviousReply: index > 0 ? () => _stepReply(turn, -1) : null,
        onNextReply: index + 1 < turn.replyCount
            ? () => _stepReply(turn, 1)
            : null,
        onOpenBacklog: _openBacklog,
        onEdit: turn.onEdit,
        onMessageActions: () => turn.showContextSheet(context),
        onReveal: turn.onReveal,
        background: widget.stageBackground,
        sprite: widget.stageSprite,
        draft: _draft,
        onSend: widget.onSend,
        onSubmit: widget.onSubmit == null ? null : _submit,
        onStop: widget.onStop,
        inputEnabled: widget.inputEnabled,
        messageId: _turnId(turn),
        status: widget.status,
        statusLabel: turn.statusLabel,
      );
    }

    final messages = [
      for (final message in widget.messages)
        if (message is ChatDialogueMessage)
          message.withReply(_replyIndex(message))
        else
          message,
    ];
    return Column(
      children: [
        Expanded(
          child: widget.searchOpen
              ? ChatSearchTranscript(
                  header: widget.header,
                  emptyState: widget.emptyState,
                  status: widget.status,
                  onClose: widget.onCloseSearch ?? () {},
                  onQueryChanged: widget.onSearchQueryChanged,
                  messages: messages,
                )
              : ChatTranscript(
                  header: widget.header,
                  emptyState: widget.emptyState,
                  status: widget.status,
                  latestRequest: _latestRequest,
                  messages: messages,
                ),
        ),
        ChatComposer(
          controller: _draft,
          onOpenActions: widget.onOpenActions,
          onSend: widget.onSend,
          onSubmit: widget.onSubmit == null ? null : _submit,
          onStop: widget.onStop,
          inputEnabled: widget.inputEnabled,
        ),
      ],
    );
  }
}
