// 执行一轮生成：路由与提示词准备、用户回合接受、流式驱动以及完成、失败或回滚收尾。
part of 'chat_view_model.dart';

final class _ChatGenerationFlow {
  _ChatGenerationFlow(this.model);

  final ChatViewModel model;

  bool _start(
    ChatSession session,
    String text,
    ChatTurn? target, {
    ChatGenerationMode mode = ChatGenerationMode.send,
    List<ChatImageAttachment> images = const [],
    ChatMessageRecord? existingUser,
    bool assistantOnly = false,
    bool preserveDraft = false,
    String? guidance,
  }) {
    if (model._disposed || model._writesFrozen || model._retiredAfterRestore) {
      return false;
    }
    model._selectionEpoch++;
    model._generationEpoch++;
    final attempt = ChatGenerationAttempt(
      session: session,
      text: text,
      retryId: target?.id,
      requiresReplyProjection: ReplyVariableProjection.isInstalledFor(
        session.id,
      ),
      mode: mode,
      images: images,
      existingUser: existingUser,
      preserveDraft: preserveDraft,
      guidance: guidance,
      guidanceSourceReply:
          mode == ChatGenerationMode.regenerate &&
              target != null &&
              guidance != null &&
              guidance.trim().isNotEmpty
          ? ReplyVariableProjection.stripDirectives(
              target.assistantText,
              sessionId: session.id,
            )
          : null,
      assistantOnly:
          assistantOnly ||
          (target != null &&
              session.messageStream.turnLinks.lastOrNull?.userMessageId ==
                  null),
      continuationPrefix: mode == ChatGenerationMode.continueReply
          ? target!.assistantText
          : '',
    );
    model._setAttempt(
      attempt,
    ); // Synchronous: no double taps before load/save awaits.
    model._eventLedger.clearDismissedRetry(session.id);
    if (!attempt.isImpersonation) {
      model._clearDeferredPresentation(session.id);
      if (session.failure != null) {
        session.failure = null;
        model._changed(session);
      }
    }
    if (attempt.mayClearDraft &&
        session.draftRevision == attempt.draftRevision) {
      session.draft = '';
      session.draftRevision++;
      session.restoredTurnId = null;
      attempt.restoreRevision = session.draftRevision;
    }
    model._notify();
    final task = _loadAndGenerate(attempt, target);
    late final Future<void> tracked;
    tracked = task.whenComplete(() => model._generationTasks.remove(tracked));
    model._generationTasks.add(tracked);
    return true;
  }

  bool _commitImpersonationDraft(
    ChatGenerationAttempt attempt, {
    bool persist = true,
  }) {
    final session = attempt.session;
    if (model._disposed ||
        !identical(model._attempts[session.id], attempt) ||
        session.draftRevision != attempt.draftRevision) {
      return false;
    }
    final candidate = attempt.takePendingCandidate();
    if (candidate == null) return false;
    session.draft = candidate;
    session.draftRevision++;
    attempt.draftRevision = session.draftRevision;
    session.restoredTurnId = null;
    if (persist) {
      model._changed(session);
    } else {
      session.changed(DateTime.now().toUtc());
    }
    return true;
  }

  void _publishImpersonationPreview(ChatGenerationAttempt attempt) {
    if (model._impersonationPreviewTimer != null ||
        !_commitImpersonationDraft(attempt)) {
      return;
    }
    // 首批立即显示；窗口内只积累，窗口结束时发布最新完整草稿。
    model._impersonationPreviewTimer = Timer(
      ChatViewModel._impersonationPreviewInterval,
      () {
        model._impersonationPreviewTimer = null;
        _publishImpersonationPreview(attempt);
      },
    );
    model._notify();
  }

  void _settleImpersonationDraft({
    bool persist = true,
    ChatGenerationAttempt? target,
  }) {
    final attempt = target ?? model._attempt;
    if (attempt == null || !attempt.isImpersonation) return;
    model._impersonationPreviewTimer?.cancel();
    model._impersonationPreviewTimer = null;
    // 收尾由调用者统一通知，避免监听器在撤销本轮前重入。
    _commitImpersonationDraft(attempt, persist: persist);
  }

  Future<void> _loadAndGenerate(
    ChatGenerationAttempt attempt,
    ChatTurn? previous,
  ) async {
    try {
      // A stopped pending save still owns its tentative routing allocation.
      final earlierSave = model._acceptanceSaves[attempt.session.id];
      if (earlierSave != null) await earlierSave;
      if (!model._current(attempt)) return;
      if (previous != null &&
          (attempt.session.turns.isEmpty ||
              attempt.session.turns.last.id != previous.id ||
              attempt.session.turns.last.selectedReply !=
                  previous.selectedReply)) {
        // A rollback can also restore a different candidate under the same turn ID.
        model._clearAttempt(attempt);
        model._notify();
        return;
      }
      final configuration = await model._modelSelection.loadConfiguration();
      if (!model._current(attempt)) return;
      final session = attempt.session;
      // Send as who the user is now, not as who they were when this opened.
      final personasRead = await model._personas.refresh();
      if (!model._current(attempt)) return;
      if (!personasRead) {
        _fail(
          attempt,
          ChatFailureKind.personaUnavailable,
          ChatTurnStatus.failed,
        );
        return;
      }
      model._personas.apply(model.sessions);
      final allocation = model._modelSelection.allocate(
        configuration,
        session: session,
        target: (attempt.isRetry || attempt.isContinuation)
            ? previous?.routing?.target
            : null,
        retry: (attempt.isRetry || attempt.isContinuation)
            ? previous?.routing
            : null,
      );
      if (allocation == null) {
        _fail(attempt, ChatFailureKind.notConfigured, ChatTurnStatus.failed);
        return;
      }
      await model._groupSpeakers.prepare(attempt, previous, configuration);
      if (!model._current(attempt)) return;
      final inputs = await model._promptInputs._loadPromptInputs(
        session,
        attempt,
        isCurrent: () => model._current(attempt),
        includeNativeRuleGenerations: !attempt.isImpersonation,
      );
      if (!model._current(attempt)) return;
      final blockedReason = attempt.nativeRules?.before.blockedSendReason;
      if (blockedReason != null) {
        model._publishNativeRuleNotices(session, [
          ...?attempt.nativeRules?.before.notices,
          blockedReason,
        ]);
        attempt.restoreDraft();
        attempt.rollbackAllocation();
        model._clearAttempt(attempt);
        model._notify();
        return;
      }
      final compile = await model._promptInputs._prepareResourceCompiler(
        session,
        attempt,
        previous,
        promptVariables: inputs.variables,
        // 卡片已保存的楼层已在规范消息流中，无需再次添加到请求末尾。
        includeUserInput:
            attempt.existingUser == null && !attempt.assistantOnly,
      );
      if (!model._current(attempt)) return;
      final primary = allocation.plan.candidates.first;
      final primaryTokenizer = primary.worldbookTokenizer;
      final compiled = await compile(primaryTokenizer);
      if (!model._current(attempt)) return;

      Future<List<ChatMessage>> assemble(
        ChatTurnPlan plan,
        WorldbookTokenizer? tokenizer, {
        String? imageModelId,
      }) async {
        final hasImages = plan.messages.any((m) => m.images.isNotEmpty);
        final activeModelId = imageModelId ?? primary.connection.modelId;
        final ChatAssembledRequest assembled;
        try {
          assembled = model._promptInputs._assembleNativeRequest(
            session: session,
            compiled: plan,
            imageModelId: activeModelId,
            throwOnExceeded: !hasImages,
            promptVariables: inputs.variables,
            memoryNote: inputs.memoryNote,
            recall: inputs.recall,
            extraSystemText: inputs.extraSystemText,
            extraNotes: inputs.extraNotes,
            fallbackExtraNotes: inputs.fallbackExtraNotes,
            injections: inputs.injections,
            modelContextTokens:
                primary.connection.contextTokens ?? configuration.contextTokens,
            sampling: attempt.sampling,
            defaultReplyTokens: model._defaultMaxTokens,
            maxRequestBytes: model._maxRequestBytes,
            counter: chatTokenCounter(tokenizer),
            trailing: attempt.isContinuation
                ? [
                    const ChatMessage(
                      role: ChatMessageRole.system,
                      content: 'Continue the assistant reply from the unfinished prefix. Add only its continuation.',
                    ),
                    ChatMessage(
                      role: ChatMessageRole.assistant,
                      content: attempt.continuationPrefix,
                    ),
                  ]
                : const [],
          );
        } on ChatRequestBudgetExceeded catch (exceeded) {
          model.compaction.recordOverflow(
            sessionId: session.id,
            estimatedTokens: exceeded.request.estimatedTokens,
            reportedContextLimit: exceeded.request.contextTokens,
          );
          rethrow;
        }
        final replyTokens = attempt.sampling.omitMaxTokens
            ? 0
            : attempt.sampling.maxTokens ?? model._defaultMaxTokens;
        final promptTokens = assembled.contextTokens == null
            ? null
            : assembled.contextTokens! - replyTokens;
        model.compaction.recordUsage(
          sessionId: session.id,
          estimatedTokens: assembled.estimatedTokens,
          promptTokens: promptTokens,
          droppedHistoryMessages: assembled.droppedHistoryMessages,
          modelId: activeModelId,
        );
        if (!hasImages) return assembled.messages;
        final reserved = attempt.sampling.omitMaxTokens
            ? 0
            : attempt.sampling.maxTokens ?? model._defaultMaxTokens;
        if (assembled.contextTokens != null &&
            assembled.estimatedTokens + reserved > assembled.contextTokens!) {
          model.compaction.recordOverflow(
            sessionId: session.id,
            estimatedTokens: assembled.estimatedTokens,
            reportedContextLimit: assembled.contextTokens,
          );
          throw ChatRequestBudgetExceeded(assembled);
        }
        // 压缩与整包字节判定由传输实现在发送前完成；这里只需确认词元预算。
        return assembled.messages;
      }

      attempt.prepareMessages = (candidate) async {
        if (!model._current(attempt)) {
          throw const ChatFailure(ChatFailureKind.interrupted);
        }
        model._promptInputs._checkNativePromptSnapshot(attempt);
        if (identical(candidate, primary)) return attempt.messages;
        final tokenizer = candidate.worldbookTokenizer;
        try {
          final plan = identical(tokenizer, primaryTokenizer)
              ? compiled
              : await compile(tokenizer);
          if (!model._current(attempt)) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          model._promptInputs._checkNativePromptSnapshot(attempt);
          final messages = await assemble(
            plan,
            tokenizer,
            imageModelId: candidate.connection.modelId,
          );
          attempt.rules = plan.rules;
          final timing = attempt.allocatedWorldbookTiming;
          if (timing != null) {
            final checkpoint = WorldbookTimingCheckpoint(
              turnId: timing.turnId,
              before: timing.before,
              after: plan.timing,
            );
            attempt.allocatedWorldbookTiming = checkpoint;
            session.worldbookTiming = checkpoint;
            if (!attempt.isContinuation) {
              attempt.updateReply(
                (reply) => ChatReply(
                  text: reply.text,
                  status: reply.status,
                  failure: reply.failure,
                  routing: reply.routing,
                  resourcePins: plan.pins,
                  sampling: reply.sampling,
                  variableReleaseRanges: reply.variableReleaseRanges,
                ),
              );
            }
            model._changed(session);
          }
          return messages;
        } on ChatRequestBudgetExceeded {
          throw const ChatFailure(ChatFailureKind.requestTooLarge);
        } on ChatResourceCompileException catch (failure) {
          throw ChatFailure(switch (failure.kind) {
            ChatResourceCompileFailureKind.missing =>
              ChatFailureKind.resourcesUnavailable,
            ChatResourceCompileFailureKind.changed =>
              ChatFailureKind.resourcesChanged,
            _ => ChatFailureKind.resourceProcessing,
          });
        }
      };
      if (attempt.isImpersonation) {
        attempt.plan = allocation.plan;
        attempt.turnId = model._catalog.nextId('draft');
        attempt.rules = const [];
        final impersonationBase = model._modelSelection.resolveSampling(
          compiled.preset?.sampling,
        );
        attempt.sampling = session.samplingOverrides.apply(
          attempt.cardPreferences?.applySamplingDefaults(impersonationBase) ??
              impersonationBase,
        );
        attempt.messages = _buildImpersonationMessages(
          session,
          attempt.text,
        );
        attempt.prepareMessages = (_) async => attempt.messages;
        await runWithUsagePurpose(
          UsagePurpose.chat,
          () => model._runner.run(
            attempt: attempt,
            isCurrent: () => model._current(attempt),
            onDelta: () {
              if (identical(model.currentSession, session)) {
                model._scheduleStreamingNotify();
              }
            },
            onReasoningDelta: () {
              if (identical(model.currentSession, session)) {
                model._scheduleStreamingNotify();
              }
            },
            onCandidateProgress: () => _publishImpersonationPreview(attempt),
            onComplete: () {
              if (!model._current(attempt)) return;
              _settleImpersonationDraft(target: attempt);
              if (!model._current(attempt)) return;
              model._clearAttempt(attempt);
              model._notify();
            },
            onFailure: (kind, status) => _fail(attempt, kind, status),
            rewriteReply: null,
          ),
        );
        return;
      }
      // Resolve the whole plan before accepting a user turn, then freeze once.
      attempt.plan = allocation.plan;
      attempt.previousCursors = session.routingCursors;
      attempt.allocatedCursors = allocation.cursors;
      session.routingCursors = allocation.cursors;
      final id = attempt.retryId ?? model._catalog.nextId('turn');
      attempt.previousWorldbookTiming = session.worldbookTiming;
      attempt.allocatedWorldbookTiming = WorldbookTimingCheckpoint(
        turnId: id,
        before:
            session.worldbookTiming?.forTurn(attempt.retryId) ??
            const WorldbookTimingState.empty(),
        after: compiled.timing,
      );
      session.worldbookTiming = attempt.allocatedWorldbookTiming;
      attempt.turnId = id;
      attempt.previousTurn = previous;
      attempt.previousRestoredTurnId = session.restoredTurnId;
      attempt.rules = compiled.rules;
      final presetSampling = model._modelSelection.resolveSampling(
        compiled.preset?.sampling,
      );
      final baseSampling =
          attempt.cardPreferences?.applySamplingDefaults(presetSampling) ??
          presetSampling;
      // Legacy retries lack a snapshot: retain pinned preset/default behavior, never new overrides.
      final sampling =
          ((attempt.isRetry || attempt.isContinuation)
              ? previous?.sampling
              : null) ??
          (!attempt.isRetry && !attempt.isContinuation
              ? session.samplingOverrides.apply(baseSampling)
              : baseSampling);
      attempt.sampling = sampling;
      final reply = ChatReply(
        text: attempt.continuationPrefix,
        status: ChatTurnStatus.generating,
        routing: ChatTurnRouting.fromPlan(allocation.plan),
        resourcePins: attempt.isContinuation
            ? previous?.resourcePins
            : compiled.pins,
        sampling: sampling,
        // 续写期间只继承旧授权，新的增量要等本次成功完成才发布。
        variableReleaseRanges: attempt.isContinuation && previous != null
            ? previous.replies[previous.selectedReply].variableReleaseRanges
            : const [],
      );
      // Resources read the conversation alone; the prompts around it are
      // laid out only now, by the preset in effect, with token/byte budget pruning.
      try {
        attempt.messages = await assemble(compiled, primaryTokenizer);
        if (!model._current(attempt)) {
          attempt.rollbackAllocation();
          return;
        }
        attempt.installPending(reply, userText: compiled.userText);
      } on ChatRequestBudgetExceeded {
        attempt.rollbackPending();
        attempt.rollbackAllocation();
        _fail(attempt, ChatFailureKind.requestTooLarge, ChatTurnStatus.failed);
        return;
      }
      if (attempt.mayClearDraft &&
          session.draftRevision == attempt.draftRevision) {
        session.draft = '';
        session.draftRevision++;
        session.restoredTurnId = null;
        attempt.restoreRevision = session.draftRevision;
      }
      if (attempt.assistantOnly && previous == null) {
        // 新回合不能继承旧回合的重试标记，但输入框原文不变。
        session.restoredTurnId = null;
      }
      session.changed(DateTime.now().toUtc());
      // Install the gate before save() notifies reentrant stop/switch listeners.
      final acceptance = Completer<bool>();
      model._acceptanceSaves[session.id] = acceptance.future;
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      // Paid requests start only after the accepted user turn is durable.
      final accepted = await saved;
      if (!accepted && !model._retiredAfterRestore) {
        _saveBlocked(attempt);
      }
      model._acceptanceSaves.remove(session.id);
      acceptance.complete(accepted);
      if (!accepted) return;
      if (attempt.images.isNotEmpty) model._attachmentDraft.clear(session.id);
      if (!attempt.assistantOnly &&
          !attempt.isRegeneration &&
          !attempt.isContinuation) {
        model._eventLedger.recordAcceptedTurn(session.id, attempt.turnId);
      }
      model._notify();
      // Stop/switch while saving cannot send late.
      if (!model._current(attempt)) {
        return;
      }
      model._promptInputs._checkNativePromptSnapshot(attempt);
      await runWithUsagePurpose(
        UsagePurpose.chat,
        () => model._runner.run(
          attempt: attempt,
          isCurrent: () => model._current(attempt),
          onDelta: () {
            model._changed(session);
            if (identical(model.currentSession, session)) {
              model._scheduleStreamingNotify();
            }
          },
          onReasoningDelta: () {
            if (identical(model.currentSession, session)) {
              model._scheduleStreamingNotify();
            }
          },
          onComplete: () async {
            try {
              await _complete(attempt);
            } catch (error) {
              debugPrint('Reply post-processing failed: ${error.runtimeType}');
              _finish(attempt);
            }
          },
          onFailure: (kind, status) => _fail(attempt, kind, status),
          onContextOverflow: (reportedLimit) => model.compaction.recordOverflow(
            sessionId: session.id,
            reportedContextLimit: reportedLimit,
          ),
          rewriteReply: attempt.rules.isEmpty
              ? null
              : (text) {
                  final isVisible = identical(model.currentSession, session);
                  return model._planner.reply(
                    text,
                    attempt.rules,
                    macros: session.macros,
                    handlesRegex: isVisible && model.cardRuntimeHandlesRegex,
                    regexRewrite: isVisible
                        ? model.cardRuntimeRegexRewrite
                        : null,
                  );
                },
        ),
      );
    } on ChatResourceCompileException catch (failure) {
      if (model._current(attempt)) {
        final kind = switch (failure.kind) {
          ChatResourceCompileFailureKind.missing =>
            ChatFailureKind.resourcesUnavailable,
          ChatResourceCompileFailureKind.changed =>
            ChatFailureKind.resourcesChanged,
          _ => ChatFailureKind.resourceProcessing,
        };
        _fail(attempt, kind, ChatTurnStatus.failed);
      }
    } on ModelConfigurationFailure catch (failure) {
      if (model._current(attempt)) {
        final kind = switch (failure.kind) {
          ModelConfigurationFailureKind.referenced ||
          ModelConfigurationFailureKind.invalid =>
            ChatFailureKind.notConfigured,
          _ => ChatFailureKind.connectionLoad,
        };
        _fail(attempt, kind, ChatTurnStatus.failed);
      }
    } on ChatFailure catch (failure) {
      if (model._current(attempt)) {
        _fail(attempt, failure.kind, ChatTurnStatus.failed);
      }
    } catch (error, stackTrace) {
      debugPrint('Chat generation preparation failed: $error\n$stackTrace');
      if (model._current(attempt)) {
        _fail(attempt, ChatFailureKind.connectionLoad, ChatTurnStatus.failed);
      }
    }
  }

  void _saveBlocked(ChatGenerationAttempt attempt) {
    final session = attempt.session;
    attempt.rollbackAllocation();
    attempt.rollbackPending();
    attempt.restoreAfterBlockedSave();
    session.pendingGroupSpeaker = null;
    session.changed(DateTime.now().toUtc());
    model._clearAttempt(attempt);
    model._notify(); // Explicit retry-save only; never auto-generates or retries IO.
  }

  void _fail(
    ChatGenerationAttempt attempt,
    ChatFailureKind kind,
    ChatTurnStatus status,
  ) {
    debugPrint('chat generation failed: $kind');
    if (!model._current(attempt)) return;
    if (attempt.isImpersonation) {
      attempt.session.failure = kind;
      _settleImpersonationDraft(target: attempt);
      model._clearAttempt(attempt);
      model._changed(attempt.session, immediate: true);
      model._notify();
      return;
    }
    attempt.session.failure = kind;
    attempt.updateReply(
      (reply) =>
          reply.withReply(text: reply.text, status: status, failure: kind),
    );
    attempt.restoreDraft();
    _finish(attempt);
  }

  Future<void> _complete(ChatGenerationAttempt attempt) async {
    if (!model._current(attempt)) {
      return;
    }
    final completedTurn = attempt.turn;
    if (completedTurn == null ||
        completedTurn.status != ChatTurnStatus.complete) {
      return;
    }
    final session = attempt.session;
    final requiresReplyProjection = attempt.requiresReplyProjection;
    final originalBranch = computeSessionBranchKey(session);
    final rulePack = attempt.nativeRules?.pack;
    final ruleState = rulePack == null
        ? null
        : attempt.nativeRules!.completionState(completedTurn.id);
    final ruleAuthorized = attempt.nativeRules?.isAuthorized ?? true;
    final settlement = await model._postReplyOps.runChecked(
      session: session,
      turn: completedTurn,
      kind: SessionOperationKind.mvuSettlement,
      idempotencyKeyOverride:
          'mvu_settlement:${session.id}:$originalBranch:${completedTurn.id}:${completedTurn.selectedReply}',
      payload: {
        'continuationPrefix': attempt.continuationPrefix,
        'requiresReplyProjection': requiresReplyProjection,
        'rulePack': rulePack == null ? null : RulePackCodec.toJson(rulePack),
        'ruleState': ruleState,
        'ruleAuthorized': rulePack != null && ruleAuthorized,
        'ruleRequiresAuthorization': attempt.nativeRules?.requiresGrant ?? false,
        'regeneration': attempt.isRegeneration,
      },
      settledBranchKey: () => computeSessionBranchKey(session),
      action: () async {
        if (!model._current(attempt)) return false;
        if (session.turns.lastOrNull?.id != completedTurn.id ||
            session.turns.lastOrNull?.status != ChatTurnStatus.complete) {
          throw const SessionOperationDeferred();
        }
        if (requiresReplyProjection &&
            !ReplyVariableProjection.isInstalledFor(session.id)) {
          model._waitingForReplyProjection = true;
          throw const SessionOperationDeferred();
        }
        final streamBeforeSettlement = session.messageStream;
        final draftBeforeSettlement = session.draft;
        final draftRevisionBeforeSettlement = session.draftRevision;
        final restoredTurnIdBeforeSettlement = session.restoredTurnId;
        final pendingSpeakerBeforeSettlement = session.pendingGroupSpeaker;
        if (requiresReplyProjection) {
          session.releaseReplyVariables(
            completedTurn,
            prefix: attempt.continuationPrefix,
          );
        }
        List<RuleGenerationRequest> ruleRequests = const [];
        if (rulePack != null && ruleState != null) {
          final outcome = ChatRuleEvaluation.completePrepared(
            session,
            completedTurn,
            pack: rulePack,
            state: ruleState,
            isAuthorized: () =>
                attempt.nativeRules?.isAuthorized ?? ruleAuthorized,
          );
          ruleRequests = outcome.generationRequests;
          if (identical(model.currentSession, session)) {
            attempt.completionRuleNotices = outcome.notices;
          }
        }
        if (attempt.isRegeneration && session.restoredTurnId == attempt.turnId) {
          session.draft = '';
          session.draftRevision++;
          session.restoredTurnId = null;
        }
        session.pendingGroupSpeaker = null;
        final settledStream = session.messageStream;
        final settledDraftRevision = session.draftRevision;
        try {
          await model._postReplyOps.recordSettledBranch(
            session,
            completedTurn,
            originalBranch,
            computeSessionBranchKey(session),
          );
        } catch (_) {
          if (identical(session.messageStream, settledStream)) {
            session.replaceMessageStream(streamBeforeSettlement);
          }
          if (session.draftRevision == settledDraftRevision) {
            session.draft = draftBeforeSettlement;
            session.draftRevision = draftRevisionBeforeSettlement;
            session.restoredTurnId = restoredTurnIdBeforeSettlement;
          }
          session.pendingGroupSpeaker ??= pendingSpeakerBeforeSettlement;
          throw const SessionOperationDeferred();
        }
        model._changed(session);
        final saved = await model._saveStable(session);
        if (!saved || !model._current(attempt)) return false;
        attempt.completionRuleRequests = ruleRequests;
        return true;
      },
    );
    if (!model._current(attempt)) return;
    if (settlement == SessionOperationOutcome.deduplicated) {
      model._clearAttempt(attempt);
      attempt.operation?.cancel();
      model._clearDeferredPresentation(session.id);
      model._notify();
      return;
    }
    if (!settlement.succeeded) {
      _finish(attempt);
      return;
    }
    if (identical(model.currentSession, session)) {
      if (attempt.completionRuleNotices.isNotEmpty) {
        model._publishNativeRuleNotices(session, attempt.completionRuleNotices);
      }
      try {
        model._consumeNativePluginEphemeral?.call(
          model._nativePromptSnapshots[attempt] ?? const [],
        );
      } catch (error) {
        debugPrint('Plugin prompt cleanup failed: ${error.runtimeType}');
      }
    }
    final branch = computeSessionBranchKey(session);
    model._clearAttempt(attempt);
    attempt.operation?.cancel();
    model._clearDeferredPresentation(session.id);
    if (branch != computeSessionBranchKey(session)) {
      model._notify();
      return;
    }
    model._eventLedger.recordCompletedReply(session.id, completedTurn.id);
    if (attempt.isRegeneration) {
      model._recordReplyRegenerated(
        session.id,
        turnId: completedTurn.id,
        swipeIndex: completedTurn.selectedReply,
      );
    }
    model._notify();
    final ruleGenerationRequests = attempt.completionRuleRequests;
    if (ruleGenerationRequests.isNotEmpty) {
      final ruleEvaluation = attempt.nativeRules;
      unawaited(
        model._postReplyOps
            .runChecked(
              session: session,
              turn: completedTurn,
              kind: SessionOperationKind.ruleEvaluation,
              action: () => model._runPostEventRuleGenerations(
                session,
                ruleGenerationRequests,
                prefix: 'rule-gen:$branch',
                isAuthorized: () =>
                    !model._disposed &&
                    identical(model.currentSession, session) &&
                    computeSessionBranchKey(session) == branch &&
                    (ruleEvaluation?.isAuthorized ?? true),
              ),
            )
            .then<void>((_) {}),
      );
    }
    unawaited(model._indexReply(session, completedTurn));
  }

  void _finish(ChatGenerationAttempt attempt) {
    if (!model._current(attempt)) return;
    attempt.discardEmptyRegeneration();
    attempt.session.pendingGroupSpeaker = null;
    model._clearAttempt(attempt);
    attempt.operation?.cancel();
    if (!attempt.isImpersonation) {
      model._clearDeferredPresentation(attempt.session.id);
    }
    model._changed(attempt.session, immediate: true);
    model._notify();
  }

  void stop() => _stop(notify: true, persist: !model._writesFrozen);

  void _stopAll({required bool notify, bool persist = true}) {
    final active = List<ChatGenerationAttempt>.of(model._attempts.values);
    if (active.isEmpty) {
      _stop(notify: notify, persist: persist);
      return;
    }
    model._groupSpeakers.cancelSelection();
    model._cancelPluginGeneration();
    model._cancelCardGeneration();
    model._cancelRuleGeneration();
    for (final attempt in active) {
      _stopAttempt(attempt, persist: persist);
    }
    if (notify) model._notify();
  }

  void _stop({required bool notify, bool persist = true}) {
    model._groupSpeakers.cancelSelection();
    final stoppedPlugin = model._cancelPluginGeneration();
    final stoppedCard = model._cancelCardGeneration();
    final stoppedRule = model._cancelRuleGeneration();
    final attempt = model._attempt;
    if (attempt == null) {
      if ((stoppedPlugin || stoppedCard || stoppedRule) && notify) {
        model._notify();
      }
      return;
    }
    _stopAttempt(attempt, persist: persist);
    if (notify) model._notify();
  }

  void _stopAttempt(ChatGenerationAttempt attempt, {required bool persist}) {
    if (!attempt.isImpersonation &&
        attempt.turn?.status == ChatTurnStatus.complete) {
      attempt.session.pendingGroupSpeaker = null;
      model._clearAttempt(attempt);
      attempt.operation?.cancel();
      model._clearDeferredPresentation(attempt.session.id);
      model._changed(attempt.session, immediate: persist);
      return;
    }
    _settleImpersonationDraft(persist: persist, target: attempt);
    attempt.session.pendingGroupSpeaker = null;
    model._clearAttempt(attempt);
    if (attempt.isImpersonation) {
      attempt.operation?.cancel();
      return;
    }
    attempt.updateReply(
      (reply) => reply
          .withReply(text: reply.text, status: ChatTurnStatus.stopped)
          .withRouting(reply.routing?.stopPending()),
    );
    attempt.restoreDraft();
    attempt.discardEmptyRegeneration();
    attempt.operation?.cancel();
    model._recordGenerationCancelled(
      attempt.session.id,
      turnId: attempt.turnId,
    );
    final pendingSave = model._acceptanceSaves[attempt.session.id];
    if (pendingSave == null) {
      if (persist) {
        model._changed(attempt.session, immediate: true);
      } else {
        attempt.session.changed(DateTime.now().toUtc());
      }
    } else {
      attempt.session.changed(DateTime.now().toUtc());
      if (persist) {
        unawaited(
          model._trackWrite(
            _saveAfterAcceptance(attempt.session, attempt.turnId, pendingSave),
          ),
        );
      }
    }
  }

  /// 代写独立组装纯对话上下文，不注入角色卡预设、世界书或插件脚本指令，
  /// 只基于当前最近对话文本生成用户的纯对白/动作。
  List<ChatMessage> _buildImpersonationMessages(
    ChatSession session,
    String instruction,
  ) {
    final messages = <ChatMessage>[
      ChatMessage(
        role: ChatMessageRole.system,
        content: [
          instruction,
          'Only output plain user dialogue or actions.',
          'Never output HTML, <script>/<style> blocks, status panels, <UpdateVariable> or any XML/JSON/system tags, code blocks, or OOC metadata.',
        ].join('\n'),
      ),
    ];
    final persona =
        session.persona ?? model.personaLibrary.resolve(session.personaId);
    final personaName = persona?.name.trim() ?? '';
    final userName = personaName.isNotEmpty ? personaName : '龙傲天';
    final charName = session.displayCharacterName;
    String clean(String raw) => _stripImpersonationNoise(raw)
        .replaceAll('{{user}}', userName)
        .replaceAll('{{char}}', charName);
    final opening = clean(session.openingText);
    if (session.openingVisibility == ChatMessageVisibility.visible &&
        opening.isNotEmpty) {
      messages.add(ChatMessage(role: ChatMessageRole.assistant, content: opening));
    }
    const maxHistoryTurns = 12;
    final visibleTurns = [
      for (final turn in session.turns)
        if (turn.status != ChatTurnStatus.generating) turn,
    ];
    final start = visibleTurns.length > maxHistoryTurns
        ? visibleTurns.length - maxHistoryTurns
        : 0;
    for (final turn in visibleTurns.sublist(start)) {
      if (turn.userVisibility == ChatMessageVisibility.visible) {
        final userText = clean(turn.userText);
        if (userText.isNotEmpty) {
          messages.add(ChatMessage(role: ChatMessageRole.user, content: userText));
        }
      }
      if (turn.assistantVisibility == ChatMessageVisibility.visible) {
        final assistantText = clean(turn.assistantText);
        if (assistantText.isNotEmpty) {
          messages.add(
            ChatMessage(role: ChatMessageRole.assistant, content: assistantText),
          );
        }
      }
    }
    messages.add(
      ChatMessage(
        role: ChatMessageRole.user,
        content:
            '请根据以上剧情，以「$userName」的身份写出下一句回复或动作（人称与当前剧情保持一致，仅输出纯文本对白/动作，不要自称 User）。',
      ),
    );
    return messages;
  }

  static final _impersonationNoisePattern = RegExp(
    r'```[\s\S]*?```|<script[^>]*>[\s\S]*?</script>|<style[^>]*>[\s\S]*?</style>|<UpdateVariable[^>]*>[\s\S]*?</UpdateVariable>|<details[^>]*>[\s\S]*?</details>|<html[^>]*>[\s\S]*?</html>|<!DOCTYPE[^>]*>',
    caseSensitive: false,
  );

  String _stripImpersonationNoise(String raw) =>
      raw.replaceAll(_impersonationNoisePattern, '').trim();

  Future<void> _saveAfterAcceptance(
    ChatSession session,
    String? pendingTurnId,
    Future<bool> saved,
  ) async {
    if (await saved) {
      // A stopped turn only survives if its original acceptance was durable.
      if (!model._writesFrozen &&
          !model._retiredAfterRestore &&
          pendingTurnId != null &&
          session.turns.any((turn) => turn.id == pendingTurnId)) {
        await model._trackWrite(model._persistence.save(session));
      }
    }
  }

  Future<ChatAuxiliaryGenerationInput> _prepareAuxiliaryGeneration(
    ChatSession session, {
    required int revision,
    required String input,
    required List<ChatMessage>? raw,
    int? maxChatHistory,
    required bool Function() isCurrent,
  }) async {
    void checkCurrent() {
      if (!isCurrent()) throw const ChatFailure(ChatFailureKind.interrupted);
    }

    try {
      checkCurrent();
      final configuration = await model._modelSelection.loadConfiguration();
      checkCurrent();
      final allocation = model._modelSelection.allocate(
        configuration,
        session: session,
        target: model._modelSelection.decisionTarget(configuration, session),
      );
      if (allocation == null) {
        throw const ChatFailure(ChatFailureKind.notConfigured);
      }
      final contentTokenizer =
          allocation.plan.candidates.first.worldbookTokenizer;
      final counter = chatTokenCounter(contentTokenizer);
      if (raw != null) {
        // 显式顺序不读取角色提示词、历史、记忆或世界书。路由始终由宿主选择。
        final sampling = session.samplingOverrides.apply(
          model._modelSelection.resolveSampling(null),
        );
        final budget = ChatRequestBudget(
          contextTokens:
              allocation.plan.candidates.first.connection.contextTokens ??
              configuration.contextTokens,
          replyTokens: sampling.omitMaxTokens
              ? 0
              : sampling.maxTokens ?? model._defaultMaxTokens,
          maxRequestBytes: model._maxRequestBytes,
        );
        final tokens = budget.promptTokens;
        final bytes = budget.maxRequestBytes;
        if ((tokens != null &&
                countRequestTokens(
                      raw.map((m) => m.content),
                      counter: counter,
                    ).total.value >
                    tokens) ||
            (bytes != null && estimateChatRequestBytes(raw) > bytes)) {
          throw const ChatFailure(ChatFailureKind.requestTooLarge);
        }
        return ChatAuxiliaryGenerationInput(
          revision: revision,
          plan: allocation.plan,
          messages: const [],
          sampling: sampling,
        );
      }
      final personasRead = await model._personas.refresh();
      checkCurrent();
      if (!personasRead) {
        throw const ChatFailure(ChatFailureKind.personaUnavailable);
      }
      final snapshot = ChatSession.fromSnapshot(session.snapshot());
      model._personas.apply([snapshot]);
      final attempt = ChatGenerationAttempt(
        session: snapshot,
        text: input,
        retryId: null,
      );
      final inputs = await model._promptInputs._loadPromptInputs(
        snapshot,
        attempt,
        isCurrent: isCurrent,
        includeNativePlugins: false,
        includeNativeRuleGenerations: false,
      );
      checkCurrent();
      final compiled = await model._promptInputs._compileResources(
        snapshot,
        attempt,
        null,
        promptVariables: inputs.variables,
        includeUserInput: input.isNotEmpty,
        allowNativeWorldbookTakeover: false,
        maxChatHistory: maxChatHistory,
        tokenizer: contentTokenizer,
      );
      checkCurrent();
      final sampling = snapshot.samplingOverrides.apply(
        model._modelSelection.resolveSampling(compiled.preset?.sampling),
      );
      return ChatAuxiliaryGenerationInput(
        revision: revision,
        plan: allocation.plan,
        sampling: sampling,
        messages: assembleChatTurnRequest(
          session: snapshot,
          compiled: compiled,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          recall: inputs.recall,
          extraSystemText: inputs.extraSystemText,
          extraNotes: inputs.extraNotes,
          modelContextTokens:
              allocation.plan.candidates.first.connection.contextTokens ??
              configuration.contextTokens,
          sampling: sampling,
          defaultReplyTokens: model._defaultMaxTokens,
          maxRequestBytes: model._maxRequestBytes,
          counter: counter,
        ),
      );
    } on ChatRequestBudgetExceeded {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    } on ChatResourceCompileException catch (failure) {
      throw ChatFailure(switch (failure.kind) {
        ChatResourceCompileFailureKind.missing =>
          ChatFailureKind.resourcesUnavailable,
        ChatResourceCompileFailureKind.changed =>
          ChatFailureKind.resourcesChanged,
        _ => ChatFailureKind.resourceProcessing,
      });
    } on ModelConfigurationFailure catch (failure) {
      throw ChatFailure(switch (failure.kind) {
        ModelConfigurationFailureKind.referenced ||
        ModelConfigurationFailureKind.invalid => ChatFailureKind.notConfigured,
        _ => ChatFailureKind.connectionLoad,
      });
    }
  }
}
