// 按 messageId 与 candidateId 直接改写消息流记录和链接状态，回合只作只读投影读取。
import 'chat_message_record.dart';
import 'chat_message_stream.dart';
import 'chat_message_visibility.dart';
import 'chat_reply.dart';
import 'chat_turn.dart';

extension ChatMessageStreamWrites on ChatMessageStream {
  int linkIndexOfTurn(String turnId) =>
      turnLinks.indexWhere((link) => link.state.id == turnId);

  int _linkIndexOfMessage(String messageId) => turnLinks.indexWhere(
    (link) =>
        link.userMessageId == messageId || link.assistantMessageId == messageId,
  );

  /// 改写一条已链接消息的可见性；首次删除清空正文并只保留选中候选身份。
  ChatMessageStream withMessageVisibility(
    String messageId,
    ChatMessageVisibility visibility,
  ) {
    final index = _linkIndexOfMessage(messageId);
    if (index < 0) return this;
    final link = turnLinks[index];
    final isUser = link.userMessageId == messageId;
    final previous = isUser
        ? link.state.userVisibility
        : link.state.assistantVisibility;
    final erase = visibility == ChatMessageVisibility.deleted &&
        previous != ChatMessageVisibility.deleted;
    final old = messages[indexOfId(messageId)];
    final record = old.withLegacyText(
      erase ? '' : old.mes,
      hidden: !visibility.includedInHistory,
      deleted: erase,
    );
    final state = projectTurnAt(index).withVisibility(
      user: isUser ? visibility : null,
      assistant: isUser ? null : visibility,
    );
    return _replaceLink(index, state, record);
  }

  /// 编辑用户消息正文，或助手消息中 [candidateId] 指定的候选（缺省为选中候选）。
  ChatMessageStream withMessageText(
    String messageId,
    String text, {
    String? candidateId,
  }) {
    final index = _linkIndexOfMessage(messageId);
    if (index < 0) return this;
    final link = turnLinks[index];
    if (link.assistantMessageId == messageId) {
      final old = messages[indexOfId(messageId)];
      return withCandidate(
        link.state.id,
        candidateId ?? old.candidateIds[old.swipeId],
        (reply) => reply.withEditedText(text),
      );
    }
    if (link.state.userVisibility == ChatMessageVisibility.deleted) return this;
    final old = messages[indexOfId(messageId)];
    return _replaceLink(
      index,
      projectTurnAt(index).withText(userText: text),
      old.withLegacyText(text, hidden: old.hidden),
    );
  }

  /// 只改写一个候选的正文与生成状态；其余候选、变量和候选信息原样保留。
  ChatMessageStream withCandidate(
    String turnId,
    String candidateId,
    ChatReply Function(ChatReply reply) update,
  ) {
    final index = linkIndexOfTurn(turnId);
    if (index < 0) return this;
    final turn = projectTurnAt(index);
    final slot = turn.assistantCandidateIds.indexOf(candidateId);
    if (slot < 0) return this;
    var reply = update(turn.replies[slot]);
    if (turn.assistantVisibility == ChatMessageVisibility.deleted) {
      reply = reply.withText('');
    }
    final old = messages[indexOfId(turnLinks[index].assistantMessageId)];
    final swipes = [...old.swipes];
    swipes[slot] = reply.text;
    return _replaceLink(
      index,
      turn.replaceReply(reply, slot),
      _assistant(old, swipes: swipes, candidateIds: old.candidateIds,
          swipeId: old.swipeId),
    );
  }

  /// 追加一个新身份候选并选中它；新候选的变量与候选信息为空。
  ChatMessageStream withAppendedCandidate(String turnId, ChatReply reply) {
    final index = linkIndexOfTurn(turnId);
    if (index < 0) return this;
    final next = projectTurnAt(index).appendReply(reply);
    final old = messages[indexOfId(turnLinks[index].assistantMessageId)];
    return _replaceLink(
      index,
      next,
      _assistant(
        old,
        swipes: [...old.swipes, reply.text],
        candidateIds: next.assistantCandidateIds,
        swipeId: next.selectedReply,
      ),
    );
  }

  /// 移除 [candidateId] 及其变量；[select] 指定移除后选中的候选身份。
  ChatMessageStream withoutCandidate(
    String turnId,
    String candidateId, {
    String? select,
  }) {
    final index = linkIndexOfTurn(turnId);
    if (index < 0) return this;
    final turn = projectTurnAt(index);
    final slot = turn.assistantCandidateIds.indexOf(candidateId);
    if (slot < 0 || turn.replies.length < 2) return this;
    final ids = [...turn.assistantCandidateIds]..removeAt(slot);
    final replies = [...turn.replies]..removeAt(slot);
    final current = turn.selectedReply;
    final selected = select != null && ids.contains(select)
        ? ids.indexOf(select)
        : current > slot
        ? current - 1
        : (current < ids.length ? current : ids.length - 1);
    final next = ChatTurn.withReplies(
      id: turn.id,
      userText: turn.userText,
      replies: replies,
      assistantCandidateIds: ids,
      selectedReply: selected,
      userVisibility: turn.userVisibility,
      assistantVisibility: turn.assistantVisibility,
    );
    final old = messages[indexOfId(turnLinks[index].assistantMessageId)];
    return _replaceLink(
      index,
      next,
      _assistant(
        old,
        swipes: [for (final reply in replies) reply.text],
        candidateIds: ids,
        swipeId: selected,
      ),
    );
  }

  /// 变量与候选信息按候选身份跟随，新身份得到空表。
  static ChatMessageRecord _assistant(
    ChatMessageRecord old, {
    required List<String> swipes,
    required List<String> candidateIds,
    required int swipeId,
  }) {
    Map<String, Object?> follow(List<Map<String, Object?>> values, String id) {
      final position = old.candidateIds.indexOf(id);
      return position < 0 ? const {} : values[position];
    }

    return ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: swipes[swipeId],
      createdAt: old.createdAt,
      swipes: swipes,
      candidateIds: candidateIds,
      swipeId: swipeId,
      variables: [for (final id in candidateIds) follow(old.variables, id)],
      swipeInfo: [for (final id in candidateIds) follow(old.swipeInfo, id)],
      extra: old.extra,
    );
  }

  ChatMessageStream _replaceLink(
    int index,
    ChatTurn state,
    ChatMessageRecord record,
  ) {
    final link = turnLinks[index];
    return copyWith(
      messages: [
        for (final message in messages)
          message.id == record.id ? record : message,
      ],
      turnLinks: [
        for (final (position, item) in turnLinks.indexed)
          position == index
              ? ChatTurnLink(
                  state: state,
                  userMessageId: link.userMessageId,
                  assistantMessageId: link.assistantMessageId,
                )
              : item,
      ],
    );
  }
}
