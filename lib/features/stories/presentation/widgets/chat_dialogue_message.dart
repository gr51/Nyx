// 以气泡或小说排版展示单条对话、替代回复与状态，并承接消息操作。
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_bookmark.dart';
import 'chat_markdown_body.dart';
import 'chat_reasoning_panel.dart';
import 'chat_search_text.dart';
import 'galgame_replies.dart';
import 'message_context_sheet.dart';

typedef ChatReplyControls = ({
  int index,
  int total,
  VoidCallback? previous,
  VoidCallback? next,
});

/// A conversation turn. Alternatives are additional versions of [body].
class ChatDialogueMessage extends StatelessWidget {
  const ChatDialogueMessage({
    super.key,
    required this.body,
    required this.isUser,
    this.speaker,
    this.portrait,
    this.alternatives = const [],
    this.replyControls,
    this.onRegenerate,
    this.onDeleteReply,
    this.onCopy,
    this.onEdit,
    this.onHide,
    this.onFold,
    this.onDelete,
    this.bookmark,
    this.onBookmark,
    this.onFork,
    this.bookmarked = false,
    this.isFolded = false,
    this.isHidden = false,
    this.statusLabel,
    this.reasoning,
    this.isStreaming = false,
  });

  final String body;
  final bool isUser;
  final String? speaker;
  final ImageProvider<Object>? portrait;
  final List<String> alternatives;
  final ChatReplyControls? replyControls;
  final VoidCallback? onRegenerate;
  final VoidCallback? onDeleteReply;
  final VoidCallback? onCopy;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onDelete;
  final ChatBookmark? bookmark;
  final VoidCallback? onBookmark;
  final VoidCallback? onFork;
  final bool bookmarked;
  final bool isFolded;
  final bool isHidden;
  final String? statusLabel;
  final String? reasoning;
  final bool isStreaming;

  String get speakerLabel {
    final name = speaker?.trim();
    return name == null || name.isEmpty ? (isUser ? '你' : '角色') : name;
  }

  int get replyCount =>
      isUser ? 1 : replyControls?.total ?? alternatives.length + 1;

  String textAt(int replyIndex) => isHidden
      ? '消息已隐藏'
      : isFolded
      ? '消息已折叠'
      : replyControls != null || replyIndex == 0
      ? body
      : alternatives[replyIndex - 1];

  VoidCallback? get onReveal => isHidden
      ? onHide
      : isFolded
      ? onFold
      : null;

  Widget withReply(int replyIndex) => replyControls != null || replyIndex == 0
      ? this
      : ChatDialogueMessage(
          key: key,
          body: textAt(replyIndex),
          isUser: isUser,
          speaker: speaker,
          portrait: portrait,
          onCopy: onCopy,
          onEdit: onEdit,
          onHide: onHide,
          onFold: onFold,
          onDelete: onDelete,
          bookmark: bookmark,
          onBookmark: onBookmark,
          onFork: onFork,
          bookmarked: bookmarked,
          isFolded: isFolded,
          isHidden: isHidden,
          statusLabel: statusLabel,
          reasoning: reasoning,
          isStreaming: isStreaming,
        );

  Future<void> showContextSheet(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => MessageContextSheet(
          preview: isHidden || isFolded ? null : body,
          onCopy: onCopy,
          onEdit: onEdit == null
              ? null
              : () {
                  Navigator.pop(context);
                  onEdit!();
                },
          onHide: _dismissThen(context, onHide),
          onFold: _dismissThen(context, onFold),
          onDelete: _dismissThen(context, onDelete),
          onRegenerate: _dismissThen(context, onRegenerate),
          onDeleteReply: _dismissThen(context, onDeleteReply),
          onBookmark: _dismissThen(context, onBookmark),
          onFork: _dismissThen(context, onFork),
          bookmarked: bookmarked,
          isFolded: isFolded,
          isHidden: isHidden,
        ),
      );

  VoidCallback? _dismissThen(BuildContext context, VoidCallback? action) =>
      action == null
      ? null
      : () {
          Navigator.pop(context);
          action();
        };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final novel = nyx.layoutMode == NyxLayoutMode.novel;
    final searching =
        context.dependOnInheritedWidgetOfExactType<ChatSearchModeScope>() !=
        null;
    final userBubble = isUser && !novel;
    final content = GestureDetector(
      onLongPress: () => showContextSheet(context),
      child: Semantics(
        hint: '长按打开消息操作',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            if (!searching &&
                !isUser &&
                !isHidden &&
                !isFolded &&
                isStreaming &&
                reasoning != null &&
                reasoning!.isNotEmpty)
              ChatReasoningPanel(text: reasoning!),
            if (isHidden || isFolded)
              TextButton.icon(
                onPressed: onReveal,
                icon: Icon(
                  isHidden
                      ? Icons.visibility_outlined
                      : Icons.unfold_more_rounded,
                ),
                label: Text(isHidden ? '消息已隐藏 · 恢复显示' : '消息已折叠 · 展开'),
              )
            else if (body.isNotEmpty)
              ChatMarkdownBody(
                body,
                isStreaming: isStreaming,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: userBubble ? nyx.bubbleUserText : nyx.text,
                  fontSize: nyx.readingSize,
                  height: nyx.lineHeight ?? (novel ? 1.75 : 1.55),
                  fontFamily: nyx.readingFontFamily,
                ),
              ),
            if (statusLabel != null)
              Text(statusLabel!, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );

    final controls = replyControls;
    final pager = controls == null
        ? null
        : GalgameReplyPager(
            index: controls.index,
            total: controls.total,
            onPrevious: controls.previous,
            onNext: controls.next,
          );

    if (novel) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [_speaker(theme, nyx), content, ?pager],
        ),
      );
    }

    final atEnd = switch (nyx.bubbleAlignment) {
      BubbleAlignment.bySpeaker => isUser,
      BubbleAlignment.start => false,
      BubbleAlignment.end => true,
    };
    final avatar = isUser
        ? PersonaAvatar(name: speakerLabel, size: 32)
        : CharacterPortrait(
            name: speakerLabel,
            image: portrait,
            width: 32,
            height: 32,
            radius: 16,
            canOpen: false,
            showZoomIcon: false,
          );
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: atEnd
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(
              nyx.bubbleMaxWidth + (nyx.showAvatar ? 40 : 0),
              constraints.maxWidth * 0.88,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: nyx.showAvatar ? 8 : 0,
            children: [
              if (nyx.showAvatar && !atEnd) avatar,
              Flexible(
                child: Column(
                  crossAxisAlignment: atEnd
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    if (nyx.showName && (speaker?.trim().isNotEmpty ?? false))
                      _speaker(theme, nyx),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(nyx.bubbleRadius),
                      child: BackdropFilter(
                        enabled: nyx.bubbleBlur > 0,
                        filter: ImageFilter.blur(
                          sigmaX: nyx.bubbleBlur,
                          sigmaY: nyx.bubbleBlur,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: (userBubble ? nyx.bubbleUser : nyx.bubbleAi)
                                .withValues(
                                  alpha: nyx.bubbleBlur > 0 ? 0.94 : 1,
                                ),
                            border: userBubble
                                ? null
                                : Border.all(color: nyx.border),
                            borderRadius: BorderRadius.circular(
                              nyx.bubbleRadius,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 12,
                            ),
                            child: content,
                          ),
                        ),
                      ),
                    ),
                    ?pager,
                  ],
                ),
              ),
              if (nyx.showAvatar && atEnd) avatar,
            ],
          ),
        ),
      ),
    );
  }

  Widget _speaker(ThemeData theme, NyxTheme nyx) => Text(
    speakerLabel,
    style: theme.textTheme.labelSmall?.copyWith(
      color: nyx.muted,
      fontWeight: FontWeight.w600,
    ),
  );
}
