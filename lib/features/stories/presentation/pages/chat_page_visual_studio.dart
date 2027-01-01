// 聊天页的视觉工坊入口、自动生图、后台定妆提炼与人设同步。
part of 'chat_page.dart';

extension _ChatPageVisualStudio on _ChatPageState {
  void _openImageGenerationSettings() {
    Navigator.of(context).pushNamed(NyxRoutes.imageGeneration);
  }

  Future<void> _runAutomaticVisualOperation(
    ChatViewModel model,
    ChatTurn turn, {
    bool castOnly = false,
  }) async {
    final session = model.currentSession;
    final token = model.captureSettings();
    if (session == null ||
        token == null ||
        turn.status != ChatTurnStatus.complete) {
      return;
    }
    final replyText = turn.assistantText.trim();
    if (!castOnly && replyText.isEmpty) return;
    final sessionId = session.id;
    final branch = computeSessionBranchKey(session);
    final candidateId = turn.assistantCandidateIdAt(turn.selectedReply);
    bool preparedCurrent() {
      final latest = session.turns.lastOrNull;
      return mounted &&
          identical(_model, model) &&
          identical(model.currentSession, session) &&
          model.isSettingsCurrent(token) &&
          computeSessionBranchKey(session) == branch &&
          latest?.id == turn.id &&
          latest?.status == ChatTurnStatus.complete &&
          latest?.selectedReply == turn.selectedReply &&
          latest?.assistantCandidateIdAt(turn.selectedReply) == candidateId;
    }

    final state = await _imageScheduler.ensureLoaded(sessionId);
    if (!preparedCurrent() || !state.autoGenerateImages) return;
    final storyContext = await _buildVisualStoryContext(
      model,
      isCurrent: preparedCurrent,
    );
    if (!preparedCurrent()) return;
    if (castOnly && _imageScheduler.extractor == null) return;
    final scope = castOnly
        ? 'cast-${sha256.convert(utf8.encode(storyContext)).toString()}'
        : 'auto';
    await model.runReplyImageOperation(
      session: session,
      turn: turn,
      scope: scope,
      action: (operationIsCurrent) async {
        bool isCurrent() =>
            preparedCurrent() &&
            operationIsCurrent() &&
            _imageScheduler.stateOf(sessionId).autoGenerateImages;
        if (!isCurrent()) return false;
        if (!castOnly) {
          final character = _character;
          final persona = model.persona;
          await _imageScheduler.seedDefaultCast(
            sessionId: sessionId,
            characterName: character?.name ?? '',
            characterAppearance: character?.description ?? '',
            characterPortraitPath: character?.portraitPath,
            personaName: persona?.name,
            personaAppearance: persona?.description ?? '',
            isCurrent: isCurrent,
          );
          if (!isCurrent()) return false;
        }
        if (castOnly) {
          if (storyContext.trim().isEmpty ||
              _imageScheduler.extractor == null) {
            return false;
          }
          await _imageScheduler.extractAndMergeCast(
            sessionId: sessionId,
            contextText: storyContext,
            isCurrent: isCurrent,
          );
          return isCurrent();
        }
        return _imageScheduler.autoGenerateForMessage(
          sessionId: sessionId,
          messageKey: ChatDisplayText.replyImageKey(sessionId, turn),
          sceneText: replyText,
          storyContextText: storyContext,
          isCurrent: isCurrent,
        );
      },
    );
  }

  void _onAutoSummaryChanged() {
    final model = _model;
    if (model == null) return;
    final serial = model.autoSummary.savedSerial;
    if (serial == _lastObservedAutoSummarySerial) return;
    _lastObservedAutoSummarySerial = serial;
    unawaited(_syncSessionCastInBackground());
  }

  void _onCompactionChanged() {
    final model = _model;
    if (model == null) return;
    final serial = model.compaction.compactedSerial;
    if (serial == _lastObservedCompactionSerial) return;
    _lastObservedCompactionSerial = serial;
    unawaited(_syncSessionCastInBackground());
  }

  Future<void> _syncSessionCastInBackground() async {
    if (!mounted) return;
    final model = _model;
    final turn = model?.currentSession?.turns.lastOrNull;
    if (model == null || turn == null) return;
    await _runAutomaticVisualOperation(model, turn, castOnly: true);
  }

  Future<String> _buildVisualStoryContext(
    ChatViewModel model, {
    bool Function()? isCurrent,
  }) async {
    final character = _character;
    final persona = model.persona;
    final session = model.currentSession;
    final contextBuffer = StringBuffer();
    if (character != null) {
      contextBuffer.writeln('【角色卡：${character.name}】');
      if (character.description.trim().isNotEmpty) {
        contextBuffer.writeln(character.description.trim());
      }
      if (character.personality.trim().isNotEmpty) {
        contextBuffer.writeln('性格：${character.personality.trim()}');
      }
      if (character.scenario.trim().isNotEmpty) {
        contextBuffer.writeln('背景与世界观：${character.scenario.trim()}');
      }
      contextBuffer.writeln();
    }
    if (persona != null && persona.name.trim().isNotEmpty) {
      contextBuffer.writeln('【玩家人设：${persona.name}】');
      if (persona.description.trim().isNotEmpty) {
        contextBuffer.writeln(persona.description.trim());
      }
      contextBuffer.writeln();
    }
    if (session != null && widget.resourceRepository != null) {
      try {
        final catalog = await widget.resourceRepository!.load();
        if (isCurrent?.call() == false) return '';
        final wbIds = <String>{
          ...session.resources.worldbookIds,
          if (session.resources.characterWorldbookId != null)
            session.resources.characterWorldbookId!,
        };
        if (wbIds.isNotEmpty) {
          final wbBuffer = StringBuffer();
          var chars = 0;
          for (final wb in catalog.worldbooks) {
            if (!wbIds.contains(wb.id)) continue;
            for (final entry in wb.entries) {
              if (!entry.enabled || entry.content.trim().isEmpty) continue;
              final line =
                  '${entry.name.trim().isNotEmpty ? '${entry.name.trim()}：' : ''}${entry.content.trim()}';
              if (chars + line.length > 2600) break;
              wbBuffer.writeln(line);
              chars += line.length;
            }
          }
          if (wbBuffer.isNotEmpty) {
            contextBuffer.writeln('【世界书设定】');
            contextBuffer.write(wbBuffer);
            contextBuffer.writeln();
          }
        }
      } catch (_) {}
    }
    final compactionSummary = session == null
        ? ''
        : session.compaction.validatedFor(session.turns).summary.trim();
    if (compactionSummary.isNotEmpty) {
      contextBuffer.writeln('【早期剧情摘要】');
      contextBuffer.writeln(compactionSummary);
      contextBuffer.writeln();
    }
    final turns = session?.turns ?? model.turns;
    final recentTurns = turns.length > 10
        ? turns.sublist(turns.length - 10)
        : turns;
    if (recentTurns.isNotEmpty) {
      contextBuffer.writeln('【最近剧情】');
      for (final turn in recentTurns) {
        final userText = turn.userText.trim();
        if (userText.isNotEmpty) {
          contextBuffer.writeln('${persona?.name ?? '用户'}：$userText');
        }
        if (turn.replies.isNotEmpty) {
          final replyIndex = turn.selectedReply.clamp(
            0,
            turn.replies.length - 1,
          );
          final replyText = turn.replies[replyIndex].text.trim();
          if (replyText.isNotEmpty) {
            contextBuffer.writeln('${character?.name ?? '角色'}：$replyText');
          }
        }
      }
    }
    return isCurrent?.call() == false ? '' : contextBuffer.toString();
  }

  Future<void> _openVisualStudio({
    String? messageKey,
    String? sceneText,
    int initialTab = 0,
  }) async {
    final model = _model;
    final sessionId = model?.sessionId;
    if (model == null || sessionId == null) return;

    final character = _character;
    final persona = model.persona;
    final session = model.currentSession;
    final token = model.captureSettings();
    if (session == null || token == null) return;
    final branch = computeSessionBranchKey(session);
    bool isCurrent() =>
        mounted &&
        identical(_model, model) &&
        identical(model.currentSession, session) &&
        model.isSettingsCurrent(token) &&
        computeSessionBranchKey(session) == branch;
    try {
      await _imageScheduler.seedDefaultCast(
        sessionId: sessionId,
        characterName: character?.name ?? '',
        characterAppearance: character?.description ?? '',
        characterPortraitPath: character?.portraitPath,
        personaName: persona?.name,
        personaAppearance: persona?.description ?? '',
        isCurrent: isCurrent,
      );
    } catch (_) {
      if (mounted && isCurrent()) {
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '角色形象加载失败，请重试',
            'Could not load the cast. Please try again.',
          ),
          isError: true,
        );
      }
      return;
    }
    if (!isCurrent()) return;

    final contextText = await _buildVisualStoryContext(
      model,
      isCurrent: isCurrent,
    );

    if (!mounted || !isCurrent()) return;
    await showSessionVisualStudioSheet(
      context: context,
      scheduler: _imageScheduler,
      sessionId: sessionId,
      storyContextText: contextText,
      onOpenImageSettings: _openImageGenerationSettings,
      onUseCastAsSessionPersona: widget.personaRepository == null
          ? null
          : (member) => isCurrent()
                ? _useCastMemberAsSessionPersona(
                    model,
                    member,
                    sessionIsCurrent: isCurrent,
                  )
                : Future.value(false),
      messageKey: messageKey,
      initialSceneText: sceneText,
      initialTab: initialTab,
    );
  }

  Future<bool> _useCastMemberAsSessionPersona(
    ChatViewModel model,
    VisualCastMember member, {
    required bool Function() sessionIsCurrent,
  }) async {
    final repo = widget.personaRepository;
    final token = model.captureSettings();
    if (repo == null || token == null) return false;
    bool isCurrent() =>
        mounted &&
        identical(_model, model) &&
        model.isSettingsCurrent(token) &&
        sessionIsCurrent();
    try {
      String? avatarId;
      if (member.referenceImagePaths.isNotEmpty) {
        final bytes = await _imageScheduler.loadImageBytes(
          member.referenceImagePaths.first,
        );
        if (!isCurrent()) return false;
        if (bytes != null && bytes.isNotEmpty) {
          try {
            avatarId = await const PersonaAvatarStore().importImage(bytes);
          } catch (_) {}
        }
      }
      if (!isCurrent()) return false;
      final library = await repo.load();
      if (!isCurrent()) return false;
      Persona? target;
      for (final existing in library.personas) {
        if (existing.name.trim().toLowerCase() ==
            member.name.trim().toLowerCase()) {
          target = existing;
          break;
        }
      }
      if (target == null) {
        final created = Persona(
          id: 'persona-cast-${DateTime.now().millisecondsSinceEpoch}',
          name: member.name.trim(),
          description: member.appearancePrompt.trim(),
          avatarId: avatarId,
        );
        await repo.save(library.withPersona(created));
        target = created;
      } else if (avatarId != null ||
          (target.description.trim().isEmpty &&
              member.appearancePrompt.trim().isNotEmpty)) {
        final updated = Persona(
          id: target.id,
          name: target.name,
          description: target.description.trim().isNotEmpty
              ? target.description
              : member.appearancePrompt.trim(),
          placement: target.placement,
          depth: target.depth,
          role: target.role,
          avatarId: avatarId ?? target.avatarId,
          title: target.title,
          lorebook: target.lorebook,
          connections: target.connections,
        );
        await repo.save(library.withPersona(updated));
        target = updated;
      }
      if (!isCurrent()) return false;
      await model.refreshPersonas();
      if (!isCurrent()) return false;
      return model.setPersona(token, target.id);
    } catch (_) {
      return false;
    }
  }

  /// 仅调试构建：文档目录存在 debug-new-session 时自动重建会话，
  /// 让授权按当前安装摘要重新签发，便于端到端验证。
  Future<void> _maybeDebugNewSession() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final marker = File('${directory.path}/debug-new-session');
      if (!await marker.exists()) return;
      final characterId = (await marker.readAsString()).trim();
      if (characterId.isEmpty) return;
      for (var attempt = 0; attempt < 40; attempt++) {
        final model = _model;
        if (model != null && model.catalogReady) {
          if (await model.debugNewSessionFor(characterId)) {
            await marker.delete();
            return;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } on Object {
      // 调试观测辅助失败不影响会话。
    }
  }
}
