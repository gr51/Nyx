// 协调聊天发送、重发、续写、扮演触发与稳定持久化跟踪。
part of 'chat_view_model.dart';

extension ChatViewModelActions on ChatViewModel {
  bool send(String text) {
    if (!canSend || (text.trim().isEmpty && draftImages.isEmpty)) return false;
    final session = currentSession!;
    final retry = retryableTurn;
    if (retry != null &&
        draftImages.isEmpty &&
        session.restoredTurnId == retry.id &&
        text.trim() == retry.userText.trim()) {
      return retryLast();
    }
    return _generation._start(session, text.trim(), null, images: draftImages);
  }

  /// 重发历史用户消息为新回合；不附带当前输入框待发图片，也不清空当前草稿。
  bool resendHistoryMessage(String text) {
    final payload = text.trim();
    if (!canSend || payload.isEmpty) return false;
    return _generation._start(
      currentSession!,
      payload,
      null,
      preserveDraft: true,
    );
  }

  bool sendWorldMapTravel(String prompt) {
    final text = prompt.trim();
    if (!canSend || text.isEmpty) return false;
    return _generation._start(currentSession!, text, null, preserveDraft: true);
  }

  /// Atomically starts a card-owned user turn with one generation attempt.
  /// There is no observable idle gap in which a separate `/trigger` can race.
  bool sendCardMessageAndGenerate(
    String text, {
    required bool Function() isAuthorized,
  }) {
    if (!canSend || text.trim().isEmpty || !isAuthorized()) return false;
    return send(text);
  }

  /// 回应卡片已保存的用户楼层；与重试、续写和输入框草稿无关。
  bool triggerCardReply(int expectedRevision) {
    if (!canSend) return false;
    final session = currentSession!;
    if (session.revision != expectedRevision) return false;
    final stream = session.messageStream;
    if (stream.messages.length >= ChatMessageStream.maxMessages ||
        stream.turnLinks.length >= ChatMessageStream.maxTurns) {
      return false;
    }
    final lastTurn = stream.turnLinks.lastOrNull;
    final lastAssistant = lastTurn == null
        ? -1
        : stream.indexOfId(lastTurn.assistantMessageId);
    for (
      var index = stream.messages.length - 1;
      index > lastAssistant;
      index--
    ) {
      final user = stream.messages[index];
      if (user.hidden || user.mes.trim().isEmpty) continue;
      if (user.role == ChatMessageRole.user) {
        return _generation._start(session, user.mes, null, existingUser: user);
      }
      break;
    }
    if (!stream.messages.any(
      (row) => !row.hidden && row.mes.trim().isNotEmpty,
    )) {
      return false;
    }
    return _generation._start(session, '', null, assistantOnly: true);
  }

  bool sendWithCurrentResources() {
    if (!canSend) return false;
    final typed = draft.trim();
    final hasDraft = typed.isNotEmpty || draftImages.isNotEmpty;
    final text = hasDraft ? typed : retryableTurn?.userText;
    if (text == null) return false;
    // 复用已保存用户消息时附件随记录历史发送；新草稿才带上待发图片。
    return _generation._start(
      currentSession!,
      text,
      null,
      images: hasDraft ? draftImages : const [],
    );
  }

  bool retryLast() {
    final turn = retryableTurn;
    if (!canSend || turn == null) {
      return false;
    }
    return _generation._start(
      currentSession!,
      turn.userText,
      turn,
      mode: ChatGenerationMode.retry,
    );
  }

  bool regenerateLast({String? guidance}) {
    if (!canRegenerate) {
      return false;
    }
    final turn = currentSession!.turns.last;
    return _generation._start(
      currentSession!,
      turn.userText,
      turn,
      mode: ChatGenerationMode.regenerate,
      guidance: guidance,
    );
  }

  /// 判断编辑后的用户回合是否可从当前位置裁剪并重新发送。
  bool canResendFromEditedTurn(String turnId) {
    if (!canSend) return false;
    final session = currentSession;
    final stream = session?.messageStream;
    if (session == null || stream == null) return false;
    final linkIndex = stream.turnLinks.indexWhere(
      (link) => link.state.id == turnId,
    );
    if (linkIndex < 0) return false;
    final targetLink = stream.turnLinks[linkIndex];
    if (linkIndex < stream.turnLinks.length - 1 &&
        stream.indexOfId(targetLink.assistantMessageId) < 0) {
      return false;
    }
    final turn = stream.projectTurns()[linkIndex];
    final canRegenerateTarget =
        (turn.userVisibility.includedInHistory ||
            targetLink.userMessageId == null) &&
        turn.assistantVisibility.includedInHistory &&
        turn.status != ChatTurnStatus.generating &&
        (turn.assistantText.isEmpty ||
            turn.replies.length < ChatTurn.maxReplies);
    final canRetryTarget =
        (turn.userVisibility.includedInHistory ||
            targetLink.userMessageId == null) &&
        turn.assistantVisibility.includedInHistory &&
        (turn.status == ChatTurnStatus.failed ||
            turn.status == ChatTurnStatus.stopped ||
            turn.status == ChatTurnStatus.truncated);
    return canRegenerateTarget || canRetryTarget;
  }

  /// 返回裁剪该历史用户回合时将被移除的后续回合数。
  int trailingTurnCountAfter(String turnId) {
    final stream = currentSession?.messageStream;
    if (stream == null) return 0;
    final linkIndex = stream.turnLinks.indexWhere(
      (link) => link.state.id == turnId,
    );
    if (linkIndex < 0) return 0;
    return stream.turnLinks.length - 1 - linkIndex;
  }

  /// 编辑某条用户消息并保存后，先确认目标回合可重新发送，再裁剪后续回合并在原位置重新发送。
  bool resendFromEditedTurn(String turnId) {
    if (!canResendFromEditedTurn(turnId)) return false;
    final session = currentSession!;
    final stream = session.messageStream;
    final linkIndex = stream.turnLinks.indexWhere(
      (link) => link.state.id == turnId,
    );
    if (linkIndex < 0) return false;
    final isLast = linkIndex == stream.turnLinks.length - 1;
    if (!isLast) {
      final targetLink = stream.turnLinks[linkIndex];
      final assistantIndex = stream.indexOfId(targetLink.assistantMessageId);
      if (assistantIndex < 0) return false;
      final keptMessages = stream.messages.sublist(0, assistantIndex + 1);
      final keptLinks = stream.turnLinks.sublist(0, linkIndex + 1);
      session.replaceMessageStream(
        stream.copyWith(messages: keptMessages, turnLinks: keptLinks),
      );
      if (session.restoredTurnId != null &&
          !keptLinks.any((link) => link.state.id == session.restoredTurnId)) {
        session.restoredTurnId = null;
      }
      session.failure = null;
      _clearDeferredPresentation(session.id);
      _changed(session, immediate: true);
      _notify();
    }
    if (canRegenerate) {
      return regenerateLast();
    }
    if (retryableTurn?.id == turnId) {
      return retryLast();
    }
    return false;
  }

  bool continueLast() {
    if (!canContinueLast) return false;
    final session = currentSession!;
    final turn = session.turns.last;
    return _generation._start(
      session,
      turn.userText,
      turn,
      mode: ChatGenerationMode.continueReply,
    );
  }

  bool impersonate() {
    if (!canImpersonate) return false;
    return _generation._start(
      currentSession!,
      _impersonationPrompt(currentSession!),
      null,
      mode: ChatGenerationMode.impersonate,
    );
  }

  String _impersonationPrompt(ChatSession session) {
    final persona =
        session.persona ?? _personas.library.resolve(session.personaId);
    final rawName = persona?.name.trim() ?? '';
    final name = rawName.isNotEmpty ? rawName : 'the user';
    final rawDescription = persona?.description.trim() ?? '';
    final description = rawDescription.isEmpty
        ? ''
        : rawDescription
              .replaceAll('{{user}}', name)
              .replaceAll('{{char}}', session.displayCharacterName);
    return [
      'Write the next in-character response as the user ($name), matching the narrative perspective of the conversation.',
      if (description.isNotEmpty) 'User persona: $description',
      'Return only the user\'s dialogue or action; do not speak as the character.',
    ].join('\n');
  }

  bool _current(ChatGenerationAttempt attempt) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      identical(_attempts[attempt.session.id], attempt) &&
      !_persistence.isDeleting(attempt.session.id) &&
      identical(_catalog.find(attempt.session.id), attempt.session);

  Future<bool> _saveStable(ChatSession session) async {
    final epoch = _selectionEpoch;
    final acceptance = _acceptanceSaves[session.id];
    if (acceptance != null && !await acceptance) {
      return false;
    }
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        epoch != _selectionEpoch) {
      return false;
    }
    final grantSave = _pluginGrantSaves[session.id];
    if (grantSave != null && !await grantSave) {
      return false;
    }
    // A freeze/resume cycle must also invalidate this continuation.
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        epoch != _selectionEpoch) {
      return false;
    }
    return _trackWrite(_persistence.save(session));
  }

  void _changed(ChatSession session, {bool immediate = false}) {
    session.changed(DateTime.now().toUtc());
    if (_writesFrozen || _retiredAfterRestore) {
      return;
    }
    if (_acceptanceSaves.containsKey(session.id) ||
        _pluginGrantSaves.containsKey(session.id)) {
      // Do not enqueue a tentative/stopped snapshot behind the acceptance save.
      return;
    }
    if (immediate) {
      unawaited(_trackWrite(_persistence.save(session)));
    } else {
      _persistence.checkpoint(session);
    }
  }

  Future<T> _trackWrite<T>(Future<T> operation, {bool reportFailure = true}) {
    late final Future<void> completion;
    completion = operation
        .then<void>(
          (result) {
            if (reportFailure && _writesFrozen && result == false) {
              _drainWriteFailed = true;
            }
          },
          onError: (Object _, StackTrace _) {
            if (_writesFrozen) {
              _drainWriteFailed = true;
            }
          },
        )
        .whenComplete(() => _inFlightWrites.remove(completion));
    _inFlightWrites.add(completion);
    return operation;
  }

}
