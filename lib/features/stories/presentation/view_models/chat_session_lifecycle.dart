part of 'chat_view_model.dart';

extension ChatSessionLifecycle on ChatViewModel {
  Future<void> selectCharacter(CharacterCard character) async {
    final launch = CharacterLaunchRequest.take(character);
    final request = ++_selectionEpoch;
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    characterSelectionError = null;
    // 角色详情页明确要求新对话时，不复用该角色已有会话。
    if (launch?.mode == CharacterLaunchMode.newSession) {
      await _admitNewSession(
        character,
        request,
        consumeUnselectedDraft: false,
        openingIndex: launch!.openingIndex,
      );
      return;
    }
    if (character.id == this.character?.id) {
      _notify();
      return;
    }
    final existing = _catalog.latestFor(character);
    if (existing != null) {
      // Existing history is a frozen snapshot, not an active-library lookup.
      openSession(existing.id);
    } else {
      await _admitNewSession(character, request, consumeUnselectedDraft: false);
    }
  }

  Future<bool> forkMessage(ChatMessageTarget target) =>
      _branches.forkMessage(target);

  /// 插件导入必须在仓库最终发布点仍能检查调用方与格式注册租约。
  bool get guardedChatImportAvailable =>
      captureSettings() != null && _catalog.repository is ChatSessionGuardedCreate;

  Future<bool> importSession(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    bool Function()? canImport,
    bool select = true,
  }) => _acceptNewSession(
    token,
    snapshot,
    expectedRevision: expectedRevision,
    useLatestCharacter: true,
    canImport: canImport,
    select: select,
  );

  Future<bool> _acceptNewSession(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool useLatestCharacter,
    bool Function()? canImport,
    bool select = true,
  }) => _trackWrite(
    _acceptNewSessionStable(
      token,
      snapshot,
      expectedRevision: expectedRevision,
      useLatestCharacter: useLatestCharacter,
      canImport: canImport,
      select: select,
    ),
    reportFailure: false,
  );

  Future<bool> _acceptNewSessionStable(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool useLatestCharacter,
    bool Function()? canImport,
    bool select = true,
  }) async {
    if (canImport?.call() == false ||
        !isSettingsCurrent(token) ||
        !canChangeModel ||
        _catalog.find(snapshot.id) != null ||
        currentSession!.revision != expectedRevision ||
        snapshot.character.id != character?.id) {
      return false;
    }
    final previous = currentSession!;
    final request = ++_selectionEpoch;
    bool current() =>
        canImport?.call() != false &&
        isSettingsCurrent(token) &&
        request == _selectionEpoch &&
        previous.revision == expectedRevision;
    _savingSessionSettings = true;
    characterSelectionError = null;
    _notify();
    try {
      if (!await _trackWrite(_persistence.save(previous)) || !current()) {
        return false;
      }
      ChatSessionSnapshot? admitted;
      void create(CharacterCard latest) {
        if (!current() || latest.id != snapshot.character.id) return;
        admitted = snapshot.copyWith(
          character: useLatestCharacter ? latest : snapshot.character,
        );
      }

      if (previous.character.isLibraryManaged ||
          snapshot.character.isLibraryManaged) {
        try {
          final repository = _characters;
          final available =
              repository != null &&
              await repository.withAvailableImported(
                snapshot.character.id,
                create,
              );
          if (!available) {
            if (current()) characterSelectionError = '角色已移除或不可用，请重新选择。';
            return false;
          }
        } on Exception {
          if (current()) characterSelectionError = '无法读取角色，请重新选择后重试。';
          return false;
        }
      } else {
        create(snapshot.character);
      }
      final next = admitted;
      if (next == null || !current()) return false;
      final repository = _catalog.repository;
      if (repository is ChatSessionGuardedCreate) {
        final saved = await _trackWrite(
          (repository as ChatSessionGuardedCreate).createGuarded(
            next,
            isCurrent: current,
          ),
          reportFailure: false,
        );
        if (!saved) return false;
      } else {
        if (canImport != null) return false;
        await _trackWrite(repository.save(next));
      }
      if (_disposed || _retiredAfterRestore) {
        return false;
      }
      // This write was accepted before freezing. Reconcile the catalog even
      // while frozen so a short snapshot cannot leave disk-only sessions.
      final shouldSelect = select && _canAcknowledgeWrite(current);
      final imported = _catalog.accept(next, select: shouldSelect);
      if (shouldSelect) {
        _settingsEpoch++;
        _clearDeferredPresentation(previous.id);
        _clearDeferredPresentation(imported.id);
      }
      _personas.apply([imported]);
      return true;
    } catch (_) {
      return false;
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  void openSession(String id) {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    _selectionEpoch++;
    characterSelectionError = null;
    final next = _catalog.find(id);
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        next == null ||
        _persistence.isDeleting(id) ||
        next == currentSession) {
      return;
    }
    _settingsEpoch++;
    final previous = currentSession;
    _clearDeferredPresentation(previous?.id);
    _clearDeferredPresentation(next.id);
    // 切换会话不中止上一会话的生成，使其在后台继续完成并落盘；仅对非生成中会话执行切换保存。
    if (previous != null && !_attempts.containsKey(previous.id)) {
      unawaited(_saveStable(previous));
    }
    _catalog.current = next;
    _notify();
    unawaited(_reconcileSessionCharacterRegexes(next));
  }

  /// 仅调试构建：按角色 ID 直接创建会话，供端到端验证使用。
  Future<bool> debugNewSessionFor(String characterId) async {
    final repository = _characters;
    if (repository == null || _disposed || _writesFrozen) return false;
    final cards = await repository.loadImported();
    final card = cards.where((item) => item.id == characterId).firstOrNull;
    if (card == null) return false;
    await newSession(card);
    return currentSession != null;
  }

  Future<void> newSession([CharacterCard? character]) async {
    final launch = character == null
        ? null
        : CharacterLaunchRequest.take(character);
    if (launch?.mode == CharacterLaunchMode.resume) {
      return selectCharacter(character!);
    }
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    final request = ++_selectionEpoch;
    final selected = character ?? this.character;
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        selected == null) {
      return;
    }
    characterSelectionError = null;
    await _admitNewSession(
      selected,
      request,
      consumeUnselectedDraft: true,
      openingIndex: launch?.openingIndex ?? 0,
    );
  }

  Future<void> _admitNewSession(
    CharacterCard selected,
    int request, {
    required bool consumeUnselectedDraft,
    int openingIndex = 0,
  }) async {
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready &&
        request == _selectionEpoch;
    CharacterCard? admitted;
    void create(CharacterCard latest) {
      if (!current() || latest.id != selected.id) return;
      admitted = latest;
    }

    if (!selected.isLibraryManaged) {
      create(selected);
    } else {
      try {
        final repository = _characters;
        final available =
            repository != null &&
            await repository.withAvailableImported(selected.id, create);
        if (current() && !available) {
          characterSelectionError = '角色已移除或不可用，请重新选择。';
          _notify();
        }
      } on Exception {
        if (current()) {
          characterSelectionError = '无法读取角色，请重新选择后重试。';
          _notify();
        }
      }
    }
    final latest = admitted;
    if (latest != null && current()) {
      await _startNewSession(
        latest,
        consumeUnselectedDraft: consumeUnselectedDraft,
        request: request,
        openingIndex: openingIndex,
      );
    }
  }

  Future<void> _startNewSession(
    CharacterCard selected, {
    required bool consumeUnselectedDraft,
    required int request,
    int openingIndex = 0,
  }) async {
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready &&
        request == _selectionEpoch;
    // 普通文本角色的规则准备可以为空；默认插件快照仍统一经过异步准入。
    final rules = await _characterScopedRegexRules(selected);
    if (!current()) return;
    final next = _catalog.create(
      selected,
      characterRegexRuleIds: rules.map((rule) => rule.id),
      publish: false,
    );
    _personas.apply([next]);
    try {
      await prepareChatOpening(
        session: next,
        rules: rules,
        matcher: _regexMatcher,
      );
    } on Object {
      if (current()) {
        characterSelectionError = '无法处理开场正则，请检查规则后重试。';
        _notify();
      }
      return;
    }
    if (!current()) return;
    final grants = await _pluginGrants.defaults(current);
    if (grants == null || !current()) return;
    _createNewSession(
      selected,
      consumeUnselectedDraft: consumeUnselectedDraft,
      grants: grants,
      prepared: next,
      openingIndex: openingIndex,
    );
  }

  void _createNewSession(
    CharacterCard selected, {
    required bool consumeUnselectedDraft,
    required List<ChatPluginGrant> grants,
    ChatSession? prepared,
    int openingIndex = 0,
  }) {
    _settingsEpoch++;
    final previous = currentSession;
    _clearDeferredPresentation(previous?.id);
    if (previous != null && !_attempts.containsKey(previous.id)) {
      unawaited(_saveStable(previous));
    }
    final next = prepared ?? _catalog.create(selected, publish: false);
    // 越界序号（角色在选择后被改短）保留默认开场白。
    if (openingIndex != 0) next.selectOpening(openingIndex);
    next.pluginGrants = ChatPluginGrant.validated(grants);
    _pluginGrants.beginInitialSave(next);
    _catalog.publishCreated(next);
    _personas.apply([next]);
    if (consumeUnselectedDraft) _transferDraft(next);
    unawaited(_trackWrite(_persistence.save(next)));
    _notify();
  }

  Future<void> _reconcileSessionCharacterRegexes(ChatSession session) async {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        session.resources.regexRuleIds.isNotEmpty ||
        !session.character.isLibraryManaged ||
        !_reconcilingSessionRegexIds.add(session.id)) {
      return;
    }
    try {
      final rules = await _characterScopedRegexRules(session.character);
      if (_disposed ||
          _writesFrozen ||
          _retiredAfterRestore ||
          !identical(currentSession, session) ||
          session.resources.regexRuleIds.isNotEmpty ||
          rules.isEmpty) {
        return;
      }
      session.resources = session.resources.withIds(ResourceKind.regex, [
        for (final rule in rules) rule.id,
      ]);
      _changed(session);
    } on Exception {
      // 补挂失败不影响当前会话阅读。
    } finally {
      _reconcilingSessionRegexIds.remove(session.id);
    }
  }

  Future<List<RegexRule>> _characterScopedRegexRules(
    CharacterCard character,
  ) async {
    final repository = resources;
    if (repository == null ||
        (!character.hasEmbeddedScripts && !character.isLibraryManaged)) {
      return const [];
    }
    final Object repo = repository;
    final query = repo is ResourceCatalogQueryRepository ? repo : null;
    try {
      List<RegexRule> filterScoped(Iterable<RegexRule> rules) => [
        for (final rule in rules)
          if (rule.scriptType == RegexScriptType.scoped &&
              characterRegexRuleIndex(character.id, rule.id) != null)
            rule,
      ];
      Future<List<RegexRule>> loadRegexRules() async {
        if (query != null) {
          return (await query.loadByKind(
            ResourceKind.regex,
          )).whereType<RegexRule>().toList(growable: false);
        }
        return (await repository.read()).regexRules;
      }

      var regexRules = await loadRegexRules();
      var scoped = filterScoped(regexRules);
      // 早期导入因整批校验失败漏掉角色正则时，从角色源文档补收编正则子集。
      final sourceRepo = _characters is CharacterSourceDocumentRepository
          ? _characters as CharacterSourceDocumentRepository
          : null;
      if (scoped.isEmpty && character.isLibraryManaged && sourceRepo != null) {
        final document = await sourceRepo.readCardSourceDocument(character.id);
        if (document != null && document.isNotEmpty) {
          try {
            final decoded = await readNativeCharacterResources(
              document,
              character.id,
            );
            final rulesToAdopt = decoded.resources
                .whereType<RegexRule>()
                .toList(growable: false);
            if (rulesToAdopt.isNotEmpty) {
              for (var attempt = 0; attempt < 3; attempt++) {
                final int expectedRevision;
                final Set<String> existingIds;
                if (query != null) {
                  final meta = await query.loadMeta();
                  expectedRevision = meta.revision;
                  existingIds = {for (final item in meta.summaries) item.id};
                } else {
                  final current = await repository.load();
                  expectedRevision = current.revision;
                  existingIds = {
                    for (final kind in ResourceKind.values)
                      for (final item in current.resources(kind)) item.id,
                  };
                }
                final missing = [
                  for (final rule in rulesToAdopt)
                    if (!existingIds.contains(rule.id)) rule,
                ];
                if (missing.isEmpty) {
                  regexRules = await loadRegexRules();
                  break;
                }
                try {
                  final updated = await repository.appendGuarded(
                    missing,
                    expectedRevision: expectedRevision,
                    checkCurrent: () {},
                  );
                  regexRules = updated.regexRules;
                  break;
                } on ResourceCatalogException catch (failure) {
                  if (failure.issue != ResourceCatalogIssue.conflict) break;
                }
              }
              scoped = filterScoped(regexRules);
            }
          } catch (_) {
            // 非原生卡或无法解析附带资源时跳过补收编。
          }
        }
      }
      // 修复早期导入器将未手动改过的角色附带正则误存为关闭状态的问题。
      var repaired = false;
      for (final rule in scoped) {
        if (!shouldRestoreScopedRegexEnabled(rule)) continue;
        try {
          final updated = await repository.update(rule.copyWith(enabled: true));
          regexRules = updated.regexRules;
          repaired = true;
        } catch (_) {
          // 单条修复失败不阻塞其余规则。
        }
      }
      if (repaired) {
        scoped = filterScoped(regexRules);
      }
      final ordered =
          [
            for (final rule in scoped)
              if (rule.enabled && rule.canExecute) rule,
          ]..sort(
            (a, b) => characterRegexRuleIndex(
              character.id,
              a.id,
            )!.compareTo(characterRegexRuleIndex(character.id, b.id)!),
          );
      // 补导入可能改变目录顺序；新会话仍遵守原卡规则顺序，不改已有会话的选择。
      return ordered.take(32).toList(growable: false);
    } on Exception {
      // A missing catalog must never prevent opening a new conversation.
      return const [];
    }
  }

  void _transferDraft(ChatSession session) {
    if (_unselectedDraft.isEmpty) return;
    // Selecting an existing chat must not silently discard its stored draft.
    if (session.draft.isEmpty) {
      session.draft = _unselectedDraft;
      session.draftRevision++;
      session.restoredTurnId = null;
      _unselectedDraft = '';
      _changed(session);
    }
  }
}
