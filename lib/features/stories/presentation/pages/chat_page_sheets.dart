// 聊天页模型、设置、记忆、表格、资源、消息编辑与书签面板入口。
part of 'chat_page.dart';

extension _ChatPageSheets on _ChatPageState {
  Future<void> _openModelPicker() async {
    final model = _model;
    if (model == null) {
      widget.onOpenModelSettings?.call();
      return;
    }
    await ChatSessionSettingsRoutes.openModel(
      context: context,
      model: model,
      repository: widget.connectionRepository!,
      defaults: _appearanceDefaults,
    );
    if (mounted) await _modelChoices?.load();
  }

  void _useGlobalModel() {
    final token = _model?.captureSettings();
    if (token != null) _model!.setModelTarget(token, null);
  }

  void _openPersonaPicker() {
    unawaited(
      ChatSessionSettingsRoutes.openPersona(
        context: context,
        model: _model!,
        defaults: _appearanceDefaults,
        personaRepository: widget.personaRepository,
      ),
    );
  }

  void _openSessionNote() {
    final model = _model;
    if (model == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openSessionNote(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
      ),
    );
  }

  void _openStoryScript() {
    final model = _model;
    if (model == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openStoryScript(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
      ),
    );
  }

  Future<void> _openGroupSettings() async {
    final model = _model;
    final token = model?.captureSettings();
    final session = model?.currentSession;
    if (model == null || token == null || session == null) return;
    final initial =
        session.group ??
        ChatGroup(members: [ChatGroupMember(character: session.character)]);
    final repository = widget.characterRepository;
    List<CharacterCard> available = const [];
    if (repository != null) {
      try {
        available = await repository.loadImported();
      } catch (_) {
        if (mounted) {
          showNyxNotice(
            context,
            NyxStrings.tr(
              context,
              '角色库暂时无法读取',
              'Could not load character library',
            ),
            isError: true,
          );
        }
        return;
      }
    }
    if (!mounted || !model.isSettingsCurrent(token)) return;
    final edited = await Navigator.of(context).push<ChatGroup>(
      MaterialPageRoute(
        builder: (_) => ChatGroupSettingsPage(
          initialGroup: initial,
          availableCharacters: available,
        ),
      ),
    );
    if (edited == null || !model.isSettingsCurrent(token)) return;
    // 只剩会话角色时回到单角色会话，不保留空壳群聊标记。
    final value = edited.members.length == 1 ? null : edited;
    final saved = await model.setGroup(token, value, expected: session.group);
    if (!saved && mounted && model.isSettingsCurrent(token)) {
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '群聊设置未保存，请重试',
          'Could not save group settings. Please try again.',
        ),
        isError: true,
      );
    }
  }

  Future<void> _openSessionMemory() async {
    final model = _model;
    final repo = widget.memoryRepository;
    final tables = widget.tableRepository;
    final token = model?.captureSettings();
    if (model == null || repo == null || token == null) return;
    final session = model.currentSession!;
    final title = session.title;
    final appearance = session.appearanceOverrides;
    final defaults = _appearanceDefaults;
    final tableSource = tables == null
        ? null
        : model.captureTableExtractionSource(token);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatAppearanceScope(
            overrides: appearance,
            defaults: defaults,
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) {
                final liveSession = model.isSettingsCurrent(token)
                    ? model.currentSession ?? session
                    : session;
                return MemorySettingsPage(
                  repository: model.isSettingsCurrent(token) ? repo : null,
                  registerBackupWriter: widget.registerBackupWriter,
                  sessionId: token.sessionId,
                  sessionTitle: title,
                  characterId: liveSession.promptCharacter.id,
                  characterName: liveSession.isGroup
                      ? liveSession.promptCharacter.name
                      : liveSession.displayCharacterName,
                  memoryVectors: model.isSettingsCurrent(token)
                      ? widget.memoryVectors
                      : null,
                  canGenerateSummary: model.canGenerateMemorySummary(token),
                  onStartSummary: () => model.startMemorySummary(token),
                  autoSummary: model.isSettingsCurrent(token)
                      ? model.autoSummary
                      : null,
                  tablesTabBuilder:
                      tables != null &&
                          tableSource != null &&
                          model.isSettingsCurrent(token)
                      ? (_) => TablesPage(
                          repository: tables,
                          sessionId: token.sessionId,
                          extractor: tableSource.extractor,
                          captureApprovalGuard:
                              tableSource.captureApprovalGuard,
                          sourceChanges: tableSource.sourceChanges,
                          embedded: true,
                        )
                      : null,
                  onConfigureModel: () {
                    if (model.isSettingsCurrent(token)) {
                      unawaited(_openModelPicker());
                    }
                  },
                );
              },
            ),
          ),
        ),
      );
    } finally {
      if (tableSource != null) model.releaseTableExtractionSource(tableSource);
    }
  }

  Future<void> _openSessionTables() async {
    final model = _model;
    final tables = widget.tableRepository;
    final token = model?.captureSettings();
    if (model == null || tables == null || token == null) return;
    final session = model.currentSession!;
    final source = model.captureTableExtractionSource(token);
    if (source == null) return;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatAppearanceScope(
            overrides: session.appearanceOverrides,
            defaults: _appearanceDefaults,
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) => model.isSettingsCurrent(token)
                  ? TablesPage(
                      repository: tables,
                      sessionId: token.sessionId,
                      extractor: source.extractor,
                      captureApprovalGuard: source.captureApprovalGuard,
                      sourceChanges: source.sourceChanges,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );
    } finally {
      model.releaseTableExtractionSource(source);
    }
  }

  bool _hasProjectedCardSurface(ChatSession? session) {
    if (session == null) return false;
    if (!hasActiveCardSurfaceRuntime(session, _nativePluginHost)) return false;
    final character = session.character;
    // 显式声明自定义协议或依赖插件的原生卡片由卡片表面接管；
    // 普通酒馆卡仅在当前会话实际投影出 HTML/脚本交互卡片时才禁用视觉小说模式。
    if (character.declaredRuntimeProtocol != null ||
        character.tags.any((tag) => tag.startsWith('requires:'))) {
      return true;
    }
    return projectChatSandboxDocuments(session, display: _display).messageKey !=
        null;
  }

  String? _galgameDisabledReason(ChatSession? session) =>
      _hasProjectedCardSurface(session)
      ? chatCardSurfaceGalgameDisabledReason
      : null;

  NyxLayoutMode? _effectiveLayoutOverride(
    ChatSession? session,
    NyxAppearance defaults,
  ) {
    if (!_hasProjectedCardSurface(session)) return null;
    final resolved = ChatAppearanceAdapter.resolve(
      session?.appearanceOverrides,
      defaults,
    ).layout;
    return resolved == NyxLayoutMode.galgame ? NyxLayoutMode.bubble : null;
  }

  void _openSessionAppearance() {
    final model = _model;
    if (model == null) {
      widget.onOpenAppearance?.call();
      return;
    }
    unawaited(
      ChatSessionSettingsRoutes.openAppearance(
        context: context,
        model: model,
        defaults: _appearanceDefaults,
        galgameDisabledReason: _galgameDisabledReason(model.currentSession),
      ),
    );
  }

  Future<void> _loadPresetNames() async {
    try {
      final repository = widget.resourceRepository!;
      final Map<String, String> names;
      if (repository is ResourceCatalogQueryRepository) {
        final meta = await (repository as ResourceCatalogQueryRepository)
            .loadMeta();
        names = {
          for (final preset in meta.summariesFor(ResourceKind.preset))
            preset.id: preset.name,
        };
      } else {
        final catalog = await repository.load();
        names = {
          for (final preset in catalog.presets) preset.id: preset.name,
        };
      }
      if (!mounted) return;
      _setState(() {
        _presetNames = names;
      });
    } catch (_) {
      // 读取失败时侧栏回退为“已指定”。
    }
  }

  void _openSessionResource(
    ResourceKind kind,
    String title,
    VoidCallback? fixture,
  ) {
    final model = _model;
    if (model == null) {
      fixture?.call();
      return;
    }
    final token = model.captureSettings();
    if (token == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openResource(
        context: context,
        model: model,
        kind: kind,
        title: title,
        defaults: _appearanceDefaults,
        onInsertQuickPhrase: (id) => ChatQuickPhraseDraftActions.insert(
          model: model,
          token: token,
          controller: _draft,
          phraseId: id,
        ),
      ),
    );
  }

  void _openSessionPlugins({String? requiredPluginId}) {
    final model = _model;
    if (model == null) {
      widget.onOpenPlugins?.call();
      return;
    }
    final packages = widget.pluginPackageRepository;
    if (packages == null) return;
    unawaited(
      ChatSessionSettingsRoutes.openPlugins(
        context: context,
        model: model,
        repository: packages,
        defaults: _appearanceDefaults,
        pluginRegistry: () => _nativePluginHost?.registry,
        requiredPluginId: requiredPluginId,
      ),
    );
  }

  void _onDraftChanged() {
    if (!_syncingDraft) _model?.setDraft(_draft.text);
  }

  Future<void> _editMessage(ChatMessagePart part, String? turnId) async {
    final model = _model;
    final edit = model?.captureMessageEdit(part, turnId);
    if (model == null || edit == null) return;
    final appearance = model.currentSession!.appearanceOverrides;
    final defaults = _appearanceDefaults;
    final result = await showDialog<ChatMessageEditResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ChatAppearanceScope(
        overrides: appearance,
        defaults: defaults,
        child: ChatMessageEditor(
          edit: edit,
          onSave: (text) => model.saveMessageEdit(edit, text),
        ),
      ),
    );
    if (!mounted || result != ChatMessageEditResult.saved) {
      return;
    }
    if (part == ChatMessagePart.user && turnId != null) {
      if (!model.canResendFromEditedTurn(turnId)) return;
      final editedSessionId = model.sessionId;
      final trailingTurns = model.trailingTurnCountAfter(turnId);
      if (trailingTurns > 0) {
        final s = NyxStrings.of(context);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(s.text('从此处重新生成？', 'Regenerate from here?')),
            content: Text(
              s.text(
                '修改已保存。继续重发将移除其后的 $trailingTurns 轮对话并重新生成回复；选择“仅保存”将保留后续记录。',
                'Edit saved. Resending will remove the following $trailingTurns turn(s) and generate a new reply. Choose "Keep edit only" to preserve later turns.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.text('仅保存', 'Keep edit only')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.text('重发并覆盖后续', 'Resend and replace')),
              ),
            ],
          ),
        );
        if (confirmed != true ||
            !mounted ||
            model.sessionId != editedSessionId) {
          return;
        }
      }
      model.resendFromEditedTurn(turnId);
    }
  }

  Future<void> _toggleBookmark(
    ChatMessageTarget target,
    ChatBookmark bookmark,
  ) async {
    final model = _model;
    final bookmarks = _bookmarks;
    if (model == null ||
        bookmarks == null ||
        !model.isMessageCurrent(target) ||
        !bookmarks.canChange ||
        !bookmark.existsIn(model.currentSession)) {
      return;
    }
    await bookmarks.set(bookmark, added: !bookmarks.contains(bookmark));
    if (!mounted ||
        !model.isSettingsCurrent(target.session) ||
        bookmarks.error == null) {
      return;
    }
    showNyxNotice(
      context,
      bookmarks.error!,
      actionLabel: NyxStrings.tr(context, '书签', 'Bookmarks'),
      onAction: _openBookmarks,
      isError: true,
    );
  }

  Future<void> _openBookmarks() async {
    final model = _model;
    final bookmarks = _bookmarks;
    final token = model?.captureSettings();
    if (model == null || bookmarks == null || token == null) return;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => ChatBookmarksSheet(
          model: bookmarks,
          isCurrent: model.isSettingsCurrent(token),
          onNavigate: (bookmark) {
            if (!model.isSettingsCurrent(token) ||
                !bookmark.existsIn(model.currentSession) ||
                !bookmarks.navigate(bookmark)) {
              return;
            }
            _setState(() => _searchOpen = false);
            Navigator.pop(context);
          },
        ),
      ),
    );
  }
}
