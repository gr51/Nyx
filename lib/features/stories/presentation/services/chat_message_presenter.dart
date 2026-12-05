// 将保存原文投影为三种排版共用消息，组合显示规则、编辑和可见性动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_bookmark.dart';
import '../view_models/chat_message_target.dart';
import '../view_models/chat_bookmarks_view_model.dart';
import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/chat_message_stream.dart';
import '../view_models/chat_display_text.dart';
import '../widgets/chat_dialogue_message.dart';
import 'chat_message_actions.dart';

List<Widget> presentChatMessages({
  required CharacterCard? character,
  required String opening,
  List<ChatTurn> turns = const [],
  /// Canonical rows. When supplied, linked rows keep the turn rendering and
  /// unlinked rows (narrator, system, script-inserted) become their own bubble
  /// at their stored position instead of disappearing.
  List<ChatMessageStreamEntry>? entries,
  /// 群聊成员；用于按消息记录的发言者 id 显示名字和头像。
  ChatGroup? group,
  List<Widget> fixtures = const [],
  ChatDisplayText? display,
  String? sessionId,
  String? generatingReasoning,
  void Function(String text)? onCopy,
  void Function(ChatMessagePart part, String? turnId)? onEdit,
  ChatMessageVisibility openingVisibility = ChatMessageVisibility.visible,
  ChatMessageActions? actions,
  ChatBookmarksViewModel? bookmarks,
  void Function(ChatMessageTarget, ChatBookmark)? onBookmark,
  Set<String> batchSelectedKeys = const {},
  void Function(ChatMessagePart part, String? turnId)? onSelectToHere,
  void Function(ChatMessagePart part, String? turnId)? onToggleBatchSelect,
  Widget? openingControls,
}) {
  String shown(String Function(String sessionId) key, String text) =>
      display == null || sessionId == null
      ? text
      : display.of(key(sessionId), text, sessionId: sessionId);
  ChatGroupMember? memberOf(ChatMessageRecord record) =>
      group?.member(ChatGroupSpeaker.of(record));
  ChatDialogueMessage message({
    required Key key,
    required String body,
    required bool isUser,
    required ChatMessagePart part,
    required ChatMessageVisibility visibility,
    List<ChatImageAttachment> images = const [],
    String? turnId,
    String? sourceRecordId,
    String? compatibilityKey,
    String? speaker,
    String? speakerPortraitPath,
    ChatGroupMember? speakerMember,
    String? statusLabel,
    ChatTurn? replyTurn,
    Widget? greetingControls,
    bool isLatest = false,
    bool editable = true,
    bool isStreaming = false,
    bool hasInlineCardSlot = false,
  }) {
    final target = actions?.model.captureMessage(part, turnId);
    final canShowReplies =
        replyTurn != null &&
        isLatest &&
        visibility == ChatMessageVisibility.visible &&
        !isStreaming;
    final canSelect =
        canShowReplies && actions?.model.canSelectReply(replyTurn.id) == true;
    void select(int index) {
      if (target != null && actions!.model.isMessageCurrent(target)) {
        actions.model.selectReply(replyTurn!.id, index);
      }
    }

    // 群聊按消息上的发言者取成员名字与头像；单角色会话沿用角色卡。
    final memberName = speakerMember?.name.trim();
    final resolvedSpeaker = isUser
        ? null
        : (memberName != null && memberName.isNotEmpty ? memberName : speaker);
    final portraitPath = isUser
        ? null
        : speakerPortraitPath ?? character?.portraitPath;
    final bookmark = sessionId == null
        ? null
        : ChatBookmark(sessionId: sessionId, part: part, turnId: turnId);
    final batchKey = '${part.name}:${turnId ?? ''}';
    return ChatDialogueMessage(
      key: key,
      body: body,
      images: images.isNotEmpty ? images : ChatImageAttachment.fromExtra(target?.record?.extra ?? const {}),
      isUser: isUser,
      sourceMessageId: isUser ? null : turnId,
      sourceRecordId: sourceRecordId ?? target?.record?.id,
      sourceSwipeIndex: isUser ? null : replyTurn?.selectedReply,
      compatibilityMessageKey: sessionId == null || isUser
          ? null
          : compatibilityKey ??
          (turnId == null
              ? ChatDisplayText.openingKey(sessionId)
              : ChatDisplayText.replyKey(sessionId, turnId)),
      speaker: resolvedSpeaker,
      portrait: portraitPath == null ? null : localImageProvider(portraitPath),
      isStreaming: isStreaming,
      hasInlineCardSlot:
          hasInlineCardSlot && visibility != ChatMessageVisibility.hidden,
      batchSelected: batchSelectedKeys.contains(batchKey),
      onToggleBatchSelect:
          onToggleBatchSelect != null && target != null && !isStreaming
          ? () => onToggleBatchSelect(part, turnId)
          : null,
      onSelectToHere:
          onSelectToHere != null && target != null && !isStreaming
          ? () => onSelectToHere(part, turnId)
          : null,
      reasoning:
          isLatest &&
              isStreaming &&
              visibility == ChatMessageVisibility.visible &&
              generatingReasoning != null
          ? display?.reasoningOf(generatingReasoning) ?? generatingReasoning
          : null,
      replyControls: canShowReplies && replyTurn.replies.length > 1
          ? (
              index: replyTurn.selectedReply,
              total: replyTurn.replies.length,
              previous: canSelect && replyTurn.selectedReply > 0
                  ? () => select(replyTurn.selectedReply - 1)
                  : null,
              next:
                  canSelect &&
                      replyTurn.selectedReply + 1 < replyTurn.replies.length
                  ? () => select(replyTurn.selectedReply + 1)
                  : null,
            )
          : null,
      greetingControls: greetingControls,
      onRegenerate:
          target != null &&
              actions != null &&
              replyTurn != null &&
              isLatest &&
              visibility == ChatMessageVisibility.visible &&
              actions.model.canRegenerate
          ? () => actions.regenerate(target)
          : null,
      onContinue:
          target != null &&
              actions != null &&
              replyTurn != null &&
              isLatest &&
              visibility == ChatMessageVisibility.visible &&
              actions.model.canContinueLast
          ? () => actions.continueLast(target)
          : null,
      onDeleteReply:
          target != null &&
              actions != null &&
              canShowReplies &&
              actions.model.canDeleteReply(target)
          ? () => actions.deleteReply(target)
          : null,
      statusLabel: visibility == ChatMessageVisibility.hidden
          ? null
          : statusLabel,
      isHidden: visibility == ChatMessageVisibility.hidden,
      isFolded: visibility == ChatMessageVisibility.folded,
      onCopy: onCopy != null &&
              visibility == ChatMessageVisibility.visible &&
              !isStreaming &&
              body.isNotEmpty
          ? () => onCopy(body)
          : null,
      onEdit:
          onEdit == null ||
              !editable ||
              visibility == ChatMessageVisibility.hidden
          ? null
          : () => onEdit(part, turnId),
      onHide: target == null
          ? null
          : () => actions!.change(
              target,
              visibility == ChatMessageVisibility.hidden
                  ? ChatMessageVisibility.visible
                  : ChatMessageVisibility.hidden,
            ),
      onFold: target == null || visibility == ChatMessageVisibility.hidden
          ? null
          : () => actions!.change(
              target,
              visibility == ChatMessageVisibility.folded
                  ? ChatMessageVisibility.visible
                  : ChatMessageVisibility.folded,
            ),
      onDelete: target == null ? null : () => actions!.delete(target),
      onTranslate:
          actions != null &&
              target?.record != null &&
              visibility == ChatMessageVisibility.visible &&
              !isStreaming &&
              body.trim().isNotEmpty
          ? () => actions.translate(target!)
          : null,
      onFork:
          target != null &&
              actions != null &&
              actions.model.canForkMessage(target)
          ? () => actions.fork(target)
          : null,
      bookmark: bookmark,
      bookmarked: bookmark != null && (bookmarks?.contains(bookmark) ?? false),
      onBookmark:
          target == null ||
              bookmark == null ||
              onBookmark == null ||
              bookmarks?.canChange != true ||
              !editable ||
              isStreaming ||
              !visibility.includedInHistory
          ? null
          : () => onBookmark(target, bookmark),
    );
  }

  final byTurn = {for (final turn in turns) turn.id: turn};
  final lastTurn = turns.isEmpty ? null : turns.last;
  return [
    if (character != null &&
        opening.trim().isNotEmpty &&
        openingVisibility != ChatMessageVisibility.deleted)
      message(
        key: ValueKey('opening:${character.id}'),
        part: ChatMessagePart.opening,
        visibility: openingVisibility,
        speaker: character.name,
        sourceRecordId: sessionId == null
            ? null
            : actions?.model.currentSession?.messageStream.openingMessageId,
        body: shown(ChatDisplayText.openingKey, opening),
        isUser: false,
        hasInlineCardSlot: sessionId != null,
        greetingControls: openingControls,
      ),
    ...fixtures,
    if (entries == null)
      for (final turn in turns) ...[
        if (turn.userVisibility != ChatMessageVisibility.deleted)
          message(
            key: ValueKey('user:${turn.id}'),
            part: ChatMessagePart.user,
            turnId: turn.id,
            visibility: turn.userVisibility,
            body: shown(
              (id) => ChatDisplayText.userKey(id, turn.id),
              turn.userText,
            ),
            isUser: true,
            editable: turn.status != ChatTurnStatus.generating,
          ),
        if (turn.assistantVisibility != ChatMessageVisibility.deleted)
          message(
            key: ValueKey('assistant:${turn.id}'),
            part: ChatMessagePart.assistant,
            turnId: turn.id,
            visibility: turn.assistantVisibility,
            speaker: character?.name,
            replyTurn: turn,
            isLatest: identical(turn, turns.last),
            sourceRecordId: actions?.model.currentSession?.messageStream.turnLinks
                .where((link) => link.state.id == turn.id)
                .map((link) => link.assistantMessageId)
                .firstOrNull,
            body: shown(
              (id) => ChatDisplayText.replyKey(id, turn.id),
              turn.assistantText,
            ),
            isUser: false,
            isStreaming: turn.status == ChatTurnStatus.generating,
            hasInlineCardSlot: true,
            editable:
                turn.status != ChatTurnStatus.generating &&
                turn.assistantText.trim().isNotEmpty,
            statusLabel: switch (turn.status) {
              ChatTurnStatus.generating => null,
              ChatTurnStatus.stopped => '已停止，回复未完成',
              ChatTurnStatus.failed => '回复失败，可重试',
              ChatTurnStatus.truncated => '回复未完成',
              ChatTurnStatus.complete => null,
            },
          ),
      ]
    else
      for (final entry in entries)
        if (entry.turn case final link?)
          if (link.userMessageId == entry.record.id)
            if ((byTurn[link.state.id]?.userVisibility ??
                    ChatMessageVisibility.deleted) !=
                ChatMessageVisibility.deleted)
              message(
                key: ValueKey('user:${link.state.id}'),
                images: ChatImageAttachment.fromExtra(entry.record.extra),
                part: ChatMessagePart.user,
                turnId: link.state.id,
                visibility:
                    byTurn[link.state.id]?.userVisibility ??
                    ChatMessageVisibility.visible,
                body: shown(
                  (id) => ChatDisplayText.userKey(id, link.state.id),
                  byTurn[link.state.id]?.userText ?? entry.record.mes,
                ),
                isUser: true,
                editable:
                    byTurn[link.state.id]?.status !=
                    ChatTurnStatus.generating,
              )
            else
              const SizedBox.shrink()
          else if (byTurn[link.state.id] case final turn?)
            if (turn.assistantVisibility != ChatMessageVisibility.deleted)
              message(
                key: ValueKey('assistant:${turn.id}'),
                part: ChatMessagePart.assistant,
                turnId: turn.id,
                visibility: turn.assistantVisibility,
                speaker: character?.name,
                speakerMember: memberOf(entry.record),
                speakerPortraitPath: memberOf(entry.record)?.character.portraitPath,
                replyTurn: turn,
                isLatest: identical(turn, lastTurn),
                body: shown(
                  (id) => ChatDisplayText.replyKey(id, turn.id),
                  turn.assistantText,
                ),
                isUser: false,
                isStreaming: turn.status == ChatTurnStatus.generating,
                sourceRecordId: entry.record.id,
                hasInlineCardSlot: true,
                editable:
                    turn.status != ChatTurnStatus.generating &&
                    turn.assistantText.trim().isNotEmpty,
                statusLabel: switch (turn.status) {
                  ChatTurnStatus.generating => null,
                  ChatTurnStatus.stopped => '已停止，回复未完成',
                  ChatTurnStatus.failed => '回复失败，可重试',
                  ChatTurnStatus.truncated => '回复未完成',
                  ChatTurnStatus.complete => null,
                },
              )
            else
              const SizedBox.shrink()
          else
            const SizedBox.shrink()
        else
          message(
            key: ValueKey('row:${entry.record.id}'),
            images: ChatImageAttachment.fromExtra(entry.record.extra),
            part: ChatMessagePart.assistant,
            compatibilityKey: sessionId == null
                ? null
                : ChatDisplayText.rowKey(sessionId, entry.record.id),
            visibility: entry.record.hidden
                ? ChatMessageVisibility.hidden
                : ChatMessageVisibility.visible,
            speaker: entry.record.role.value == 'user'
                ? null
                : entry.record.name,
            speakerMember: memberOf(entry.record),
            speakerPortraitPath: memberOf(entry.record)?.character.portraitPath,
            body: shown(
              (id) => ChatDisplayText.rowKey(id, entry.record.id),
              entry.record.mes,
            ),
            isUser: entry.record.role.value == 'user',
            hasInlineCardSlot: entry.record.role.value != 'user',
            editable: false,
          ),
  ];
}
