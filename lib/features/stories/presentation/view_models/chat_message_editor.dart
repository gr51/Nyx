// 捕获并校验消息目标，处理正文编辑、可见性隐藏、候选切换与回复删除。
part of 'chat_view_model.dart';

final class _ChatMessageEditor {
  _ChatMessageEditor(this.model);

  final ChatViewModel model;

  ChatMessageRecord? _messageRecordFor(
    ChatSession session,
    ChatMessagePart part,
    ChatTurn? turn,
  ) {
    final stream = session.messageStream;
    if (part == ChatMessagePart.opening) return stream.opening;
    final link = stream.turnLinks
        .where((link) => link.state.id == turn?.id)
        .firstOrNull;
    if (link == null) return null;
    final id = part == ChatMessagePart.user
        ? link.userMessageId
        : link.assistantMessageId;
    return id == null ? null : stream.messageAt(stream.indexOfId(id));
  }

  ChatMessageTarget? captureMessage(ChatMessagePart part, [String? turnId]) {
    final token = model.captureSettings();
    if (token == null || !model.canChangeModel) return null;
    final session = model.currentSession!;
    ChatTurn? selected;
    if (part != ChatMessagePart.opening) {
      for (final turn in session.turns) {
        if (turn.id == turnId) selected = turn;
      }
      if (selected == null || selected.status == ChatTurnStatus.generating) {
        return null;
      }
    }
    final visibility = switch (part) {
      ChatMessagePart.opening => session.openingVisibility,
      ChatMessagePart.user => selected!.userVisibility,
      ChatMessagePart.assistant => selected!.assistantVisibility,
    };
    final original = switch (part) {
      ChatMessagePart.opening => session.opening,
      ChatMessagePart.user => selected!.userText,
      ChatMessagePart.assistant => selected!.assistantText,
    };
    if (visibility == ChatMessageVisibility.deleted ||
        (part == ChatMessagePart.opening && original.isEmpty)) {
      return null;
    }
    final record = _messageRecordFor(session, part, selected);
    if (record == null) return null;
    return ChatMessageTarget(
      session: token,
      generation: model._generationEpoch,
      part: part,
      visibility: visibility,
      original: original,
      record: record,
      turn: selected,
    );
  }

  bool isMessageCurrent(ChatMessageTarget target) {
    if (!model.isSettingsCurrent(target.session) ||
        !model.canChangeModel ||
        target.generation != model._generationEpoch) {
      return false;
    }
    final current = captureMessage(target.part, target.turn?.id);
    if (current == null ||
        target.record == null ||
        !identical(current.record, target.record) ||
        current.visibility != target.visibility ||
        current.original != target.original) {
      return false;
    }
    if (target.part == ChatMessagePart.opening) {
      return current.turn == null && target.turn == null;
    }
    return current.turn != null &&
        target.turn != null &&
        current.turn!.id == target.turn!.id;
  }

  bool setMessageVisibility(
    ChatMessageTarget target,
    ChatMessageVisibility value,
  ) {
    if (!isMessageCurrent(target)) return false;
    if (target.visibility == value) return true;
    final session = model.currentSession!;
    if (target.part == ChatMessagePart.opening) {
      session.openingVisibility = value;
      if (value == ChatMessageVisibility.deleted) session.opening = '';
    } else {
      final turnId = target.turn!.id;
      final index = session.turns.indexWhere((t) => t.id == turnId);
      if (index < 0) return false;
      // 按捕获的稳定消息身份改写，回合身份保持不变。
      session.replaceMessageStream(
        session.messageStream.withMessageVisibility(target.record!.id, value),
      );
      if (value == ChatMessageVisibility.deleted) {
        if (session.restoredTurnId == turnId) session.restoredTurnId = null;
        if (index == session.turns.length - 1) session.failure = null;
      }
    }
    model._clearDeferredPresentation(session.id);
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  /// Applies captured targets together with one session revision and save.
  Future<bool> applyBatchVisibility(
    List<ChatMessageTarget> targets,
    ChatMessageVisibility visibility,
  ) async {
    if (!model.canChangeModel || targets.isEmpty) return false;
    final session = model.currentSession!;
    if (targets.any(
      (target) =>
          !model.isSettingsCurrent(target.session) ||
          target.generation != model._generationEpoch ||
          target.session.sessionId != session.id ||
          !isMessageCurrent(target),
    )) {
      return false;
    }
    final result = applyChatBatchVisibility(
      session: session,
      targets: [
        for (final target in targets)
          ChatBatchVisibilityTarget(part: target.part, turnId: target.turn?.id),
      ],
      visibility: visibility,
    );
    session.openingVisibility = result.openingVisibility;
    session.opening = result.opening;
    // 只把批处理确实改动的消息按 messageId 写回消息流。
    final stream = session.messageStream;
    var next = stream;
    for (final link in stream.turnLinks) {
      final turn = result.turns.firstWhere((item) => item.id == link.state.id);
      final userId = link.userMessageId;
      if (userId != null && turn.userVisibility != link.state.userVisibility) {
        next = next.withMessageVisibility(userId, turn.userVisibility);
      }
      if (turn.assistantVisibility != link.state.assistantVisibility) {
        next = next.withMessageVisibility(
          link.assistantMessageId,
          turn.assistantVisibility,
        );
      }
    }
    if (!identical(next, stream)) session.replaceMessageStream(next);
    if (visibility == ChatMessageVisibility.deleted) {
      if (targets.any((target) => target.turn?.id == session.restoredTurnId)) {
        session.restoredTurnId = null;
      }
      if (session.turns.isNotEmpty &&
          session.turns.last.status != ChatTurnStatus.generating) {
        session.failure = session.turns.last.failure;
      }
    }
    if (visibility == ChatMessageVisibility.deleted) {
      final firstTarget = targets.firstOrNull;
      model._recordMessageDeleted(
        session.id,
        messageId: firstTarget?.turn?.id,
        turnId: firstTarget?.turn?.id,
        part: firstTarget?.part.name ?? 'message',
        count: targets.length,
      );
      unawaited(
        model._evaluateNativeRuleEvent(
          session,
          RuleTriggerEvent.messageDeleted,
          messageId: firstTarget?.turn?.id,
          swipeIndex: firstTarget?.turn?.selectedReply ?? 0,
          eventPayload: {
            'deletedCount': targets.length,
            if (firstTarget?.turn != null) 'turnId': firstTarget!.turn!.id,
            if (firstTarget != null) 'part': firstTarget.part.name,
          },
        ),
      );
    }
    model._clearDeferredPresentation(session.id);
    model._changed(session);
    final saved = model._trackWrite(model._persistence.save(session));
    model._notify();
    return saved;
  }

  ChatMessageEdit? captureMessageEdit(ChatMessagePart part, [String? turnId]) {
    if (!model.canEditMessages || captureMessage(part, turnId) == null) {
      return null;
    }
    final session = model.currentSession!;
    ChatTurn? selected;
    if (part != ChatMessagePart.opening) {
      for (final turn in session.turns) {
        if (turn.id == turnId) selected = turn;
      }
      if (selected == null || selected.status == ChatTurnStatus.generating) {
        return null;
      }
    }
    final text = switch (part) {
      ChatMessagePart.opening => session.opening,
      ChatMessagePart.user => selected!.userText,
      ChatMessagePart.assistant => selected!.assistantText,
    };
    if (text.trim().isEmpty) return null;
    final record = _messageRecordFor(session, part, selected);
    if (record == null) return null;
    return ChatMessageEdit(
      settings: model.captureSettings()!,
      generation: model._generationEpoch,
      part: part,
      original: text,
      record: record,
      turn: selected,
    );
  }

  bool _editIsCurrent(ChatMessageEdit edit) {
    if (!model.isSettingsCurrent(edit.settings) ||
        edit.generation != model._generationEpoch ||
        model.busy) {
      return false;
    }
    final session = model.currentSession!;
    if (edit.record == null ||
        !identical(
          _messageRecordFor(session, edit.part, edit.turn),
          edit.record,
        )) {
      return false;
    }
    if (edit.part == ChatMessagePart.opening) {
      return session.openingVisibility != ChatMessageVisibility.deleted &&
          session.opening == edit.original;
    }
    final captured = edit.turn;
    final current = session.turns
        .where((turn) => turn.id == captured?.id)
        .firstOrNull;
    if (captured == null || current == null) return false;
    // 回合只是可重建投影；目标消息记录未变时，不以投影对象引用判定过期。
    if (edit.part == ChatMessagePart.user) {
      return current.userText == edit.original &&
          current.userVisibility == captured.userVisibility &&
          current.userVisibility != ChatMessageVisibility.deleted;
    }
    return current.assistantText == edit.original &&
        current.assistantVisibility == captured.assistantVisibility &&
        current.assistantVisibility != ChatMessageVisibility.deleted &&
        current.assistantCandidateIds[current.selectedReply] ==
            captured.assistantCandidateIds[captured.selectedReply];
  }

  Future<ChatMessageEditResult> saveMessageEdit(
    ChatMessageEdit edit,
    String text,
  ) async {
    if (!model.canEditMessages || !_editIsCurrent(edit)) {
      return ChatMessageEditResult.stale;
    }
    if (!ChatMessageLimits.accepts(edit.part, text)) {
      return ChatMessageEditResult.invalid;
    }
    if (text == edit.original) return ChatMessageEditResult.unchanged;
    final session = model.currentSession!;
    final selection = session.resources;
    model._editingMessage = true;
    model._notify();
    try {
      final String rewritten;
      try {
        rewritten = await rewriteChatMessageEdit(
          text: text,
          part: edit.part,
          ruleIds: selection.regexRuleIds,
          resources: model.resources,
          matcher: model._regexMatcher,
          macros: session.macros,
          selection: selection,
        );
      } catch (_) {
        return ChatMessageEditResult.regexFailed;
      }
      if (!_editIsCurrent(edit) || session.resources != selection) {
        return ChatMessageEditResult.stale;
      }
      if (!ChatMessageLimits.accepts(edit.part, rewritten)) {
        return ChatMessageEditResult.invalid;
      }
      if (rewritten == edit.original) return ChatMessageEditResult.unchanged;
      if (edit.part == ChatMessagePart.opening) {
        session.opening = rewritten;
      } else {
        final record = edit.record!;
        session.replaceMessageStream(
          session.messageStream.withMessageText(
            record.id,
            rewritten,
            candidateId: edit.part == ChatMessagePart.assistant
                ? record.candidateIds[record.swipeId]
                : null,
          ),
        );
        if (edit.part == ChatMessagePart.user &&
            session.restoredTurnId == edit.turn!.id) {
          session.restoredTurnId = null;
        }
      }
      model._clearDeferredPresentation(session.id);
      session.changed(DateTime.now().toUtc());
      final saved = await model._trackWrite(model._persistence.save(session));
      if (saved) {
        unawaited(model._postReplyOps.invalidateStale(session));
        model._recordMessageEdited(
          session.id,
          messageId: edit.record?.id,
          turnId: edit.turn?.id,
          part: edit.part.name,
        );
        unawaited(
          model._evaluateNativeRuleEvent(
            session,
            RuleTriggerEvent.messageEdited,
            messageText: rewritten,
            swipeIndex: edit.turn?.selectedReply ?? 0,
            messageId: edit.record?.id,
            eventId: 'messageEdited:${session.revision}',
            eventPayload: {
              'part': edit.part.name,
              if (edit.turn != null) 'turnId': edit.turn!.id,
              if (edit.record != null) 'messageId': edit.record!.id,
            },
          ),
        );
      }
      return saved
          ? ChatMessageEditResult.saved
          : ChatMessageEditResult.saveFailed;
    } finally {
      model._editingMessage = false;
      model._notify();
    }
  }

  bool canSelectReply(String turnId) {
    final current = model.currentSession;
    final stream = current?.messageStream;
    if (!model.canSend ||
        !model.canChangeModel ||
        current == null ||
        stream == null ||
        stream.turnLinks.isEmpty) {
      return false;
    }
    final link = stream.turnLinks.last;
    if (link.state.id != turnId) return false;
    final turn = stream.projectTurns().last;
    return turn.replies.length > 1 &&
        turn.assistantVisibility != ChatMessageVisibility.deleted &&
        turn.status != ChatTurnStatus.generating;
  }

  bool selectReply(String turnId, int index) {
    if (!canSelectReply(turnId)) {
      return false;
    }
    final session = model.currentSession!;
    final stream = session.messageStream;
    final linkIndex = stream.turnLinks.indexWhere(
      (link) => link.state.id == turnId,
    );
    if (linkIndex < 0 || linkIndex != stream.turnLinks.length - 1) {
      return false;
    }
    final link = stream.turnLinks[linkIndex];
    final previous = stream.projectTurns()[linkIndex];
    if (index < 0 ||
        index >= previous.replies.length ||
        index == previous.selectedReply) {
      return false;
    }
    final messageIndex = stream.indexOfId(link.assistantMessageId);
    final message = stream.messageAt(messageIndex);
    final selectedMessage = message?.selectSwipe(index);
    if (message == null || selectedMessage == null) return false;
    final selected = previous.selectReply(index);
    session.replaceMessageStream(
      stream.copyWith(
        messages: [
          for (final item in stream.messages)
            item.id == selectedMessage.id ? selectedMessage : item,
        ],
        turnLinks: [
          for (var i = 0; i < stream.turnLinks.length; i++)
            if (i == linkIndex)
              ChatTurnLink(
                state: selected,
                userMessageId: link.userMessageId,
                assistantMessageId: link.assistantMessageId,
              )
            else
              stream.turnLinks[i],
        ],
      ),
    );
    // Selection is now the source of the generation banner, including an
    // error left by an empty alternative that was discarded after failing.
    session.failure = selected.failure;
    model._clearDeferredPresentation(session.id);
    model._changed(session, immediate: true);
    model._notify();
    unawaited(model._postReplyOps.invalidateStale(session));
    unawaited(
      model._evaluateNativeRuleEvent(
        session,
        RuleTriggerEvent.swipeChanged,
        messageText: selected.assistantText,
        swipeIndex: selected.selectedReply,
        messageId: selectedMessage.id,
        eventId: 'swipeChanged:${session.revision}',
        eventPayload: {
          'turnId': selected.id,
          'messageId': selectedMessage.id,
          'previousSwipeIndex': previous.selectedReply,
          'swipeIndex': selected.selectedReply,
        },
      ),
    );
    return true;
  }

  bool canDeleteReply(ChatMessageTarget target) =>
      isMessageCurrent(target) &&
      target.part == ChatMessagePart.assistant &&
      target.turn != null &&
      canSelectReply(target.turn!.id);

  bool deleteReply(ChatMessageTarget target) {
    if (!canDeleteReply(target)) {
      return false;
    }
    final session = model.currentSession!;
    session.replaceMessageStream(
      session.messageStream.removeSelectedReply(target.turn!.id),
    );
    final updatedTurn = session.messageStream.projectTurns().last;
    session.failure = updatedTurn.failure;
    model._recordMessageDeleted(
      session.id,
      messageId: target.turn!.id,
      turnId: target.turn!.id,
      part: 'reply',
      count: 1,
    );
    model._clearDeferredPresentation(session.id);
    model._changed(session, immediate: true);
    model._notify();
    unawaited(
      model._evaluateNativeRuleEvent(
        session,
        RuleTriggerEvent.messageDeleted,
        messageText: updatedTurn.assistantText,
        swipeIndex: updatedTurn.selectedReply,
        messageId: target.turn!.id,
        eventId: 'replyDeleted:${session.revision}',
        eventPayload: {
          'turnId': target.turn!.id,
          'part': 'reply',
          'swipeIndex': updatedTurn.selectedReply,
        },
      ),
    );
    return true;
  }
}

mixin _ChatMessageEditorFacadeMixin on _ChatViewModelBase {
  ChatMessageTarget? captureMessage(ChatMessagePart part, [String? turnId]) =>
      _messageEditor.captureMessage(part, turnId);

  bool isMessageCurrent(ChatMessageTarget target) =>
      _messageEditor.isMessageCurrent(target);

  bool setMessageVisibility(
    ChatMessageTarget target,
    ChatMessageVisibility value,
  ) => _messageEditor.setMessageVisibility(target, value);

  /// Applies captured targets together with one session revision and save.
  Future<bool> applyBatchVisibility(
    List<ChatMessageTarget> targets,
    ChatMessageVisibility visibility,
  ) => _messageEditor.applyBatchVisibility(targets, visibility);

  ChatMessageEdit? captureMessageEdit(ChatMessagePart part, [String? turnId]) =>
      _messageEditor.captureMessageEdit(part, turnId);

  Future<ChatMessageEditResult> saveMessageEdit(
    ChatMessageEdit edit,
    String text,
  ) => _messageEditor.saveMessageEdit(edit, text);

  bool canSelectReply(String turnId) => _messageEditor.canSelectReply(turnId);

  bool selectReply(String turnId, int index) =>
      _messageEditor.selectReply(turnId, index);

  bool canDeleteReply(ChatMessageTarget target) =>
      _messageEditor.canDeleteReply(target);

  bool deleteReply(ChatMessageTarget target) =>
      _messageEditor.deleteReply(target);
}
