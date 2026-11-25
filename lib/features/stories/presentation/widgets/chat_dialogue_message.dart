// 以气泡或小说排版展示单条对话、替代回复与状态，并承接消息操作。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'chat_markdown_body.dart';
import 'message_context_sheet.dart';

/// A conversation turn. Alternatives are additional versions of [body].
class ChatDialogueMessage extends StatelessWidget {
  const ChatDialogueMessage({
    super.key,
    required this.body,
    required this.isUser,
    this.speaker,
    this.alternatives = const [],
    this.onCopy,
    this.onEdit,
    this.onHide,
    this.onFold,
    this.onDelete,
    this.isFolded = false,
    this.isHidden = false,
    this.statusLabel,
    this.isStreaming = false,
  });

  final String body;
  final bool isUser;
  final String? speaker;
  final List<String> alternatives;
  final VoidCallback? onCopy;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onDelete;
  final bool isFolded;
  final bool isHidden;
  final String? statusLabel;
  final bool isStreaming;

  String get speakerLabel {
    final name = speaker?.trim();
    return name == null || name.isEmpty ? (isUser ? '你' : '角色') : name;
  }

  int get replyCount => isUser ? 1 : alternatives.length + 1;

  String textAt(int replyIndex) => isHidden
      ? '消息已隐藏'
      : isFolded
      ? '消息已折叠'
      : replyIndex == 0 ? body : alternatives[replyIndex - 1];

  VoidCallback? get onReveal => isHidden ? onHide : isFolded ? onFold : null;

  Widget withReply(int replyIndex) => replyIndex == 0
      ? this
      : ChatDialogueMessage(
          key: key,
          body: textAt(replyIndex),
          isUser: isUser,
          speaker: speaker,
          onCopy: onCopy,
          onEdit: onEdit,
          onHide: onHide,
          onFold: onFold,
          onDelete: onDelete,
          isFolded: isFolded,
          isHidden: isHidden,
          statusLabel: statusLabel,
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
          isFolded: isFolded,
          isHidden: isHidden,
        ),
      );

  VoidCallback? _dismissThen(BuildContext context, VoidCallback? action) =>
      action == null ? null : () {
        Navigator.pop(context);
        action();
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final novel = nyx.layoutMode == NyxLayoutMode.novel;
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
            if (isHidden || isFolded)
              TextButton.icon(
                onPressed: onReveal,
                icon: Icon(isHidden ? Icons.visibility_outlined : Icons.unfold_more_rounded),
                label: Text(isHidden ? '消息已隐藏 · 恢复显示' : '消息已折叠 · 展开'),
              )
            else if (body.isNotEmpty)
              ChatMarkdownBody(
                body,
                isStreaming: isStreaming,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: userBubble ? nyx.bubbleUserText : nyx.text,
                  fontSize: nyx.readingSize,
                  height: novel ? 1.75 : 1.55,
                ),
              ),
            if (statusLabel != null)
              Text(statusLabel!, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );

    if (novel) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [_speaker(theme, nyx), content],
        ),
      );
    }

    final alignment = userBubble
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart;
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: alignment,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(310.0, constraints.maxWidth * 0.88),
          ),
          child: Column(
            crossAxisAlignment: userBubble
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (speaker?.trim().isNotEmpty ?? false) _speaker(theme, nyx),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: userBubble ? nyx.bubbleUser : nyx.bubbleAi,
                  border: userBubble ? null : Border.all(color: nyx.border),
                  borderRadius: BorderRadius.circular(nyx.bubbleRadius),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                  child: content,
                ),
              ),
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
