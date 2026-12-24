// 为一次生成冻结并装配提示词输入：变量、记忆、表格、规则、插件注入与资源规划。
part of 'chat_view_model.dart';

final class _ChatPromptInputLoader {
  _ChatPromptInputLoader(this.model);

  final ChatViewModel model;
  static final _nativeRegexReplyTrigger = RegexRule(
    id: 'nyx-native-regex-reply',
    name: '卡运行时回复改写',
    pattern: '',
    replacement: '',
    enabled: false,
  );

  void _checkNativePromptSnapshot(ChatGenerationAttempt attempt) {
    final used = model._nativePromptSnapshots[attempt];
    if (used == null || used.isEmpty) return;
    final active = model._nativePluginInjections?.call() ?? const [];
    if (used.any(
      (item) => !active.any((current) => identical(current, item)),
    )) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  ChatAssembledRequest _assembleNativeRequest({
    required ChatSession session,
    required ChatTurnPlan compiled,
    required List<NyxPromptInjection> injections,
    ChatPromptDryRun? dryRun,
    ChatPromptVariables? promptVariables,
    DepthNote? memoryNote,
    MemoryRecallCandidates? recall,
    String? extraSystemText,
    List<DepthNote> extraNotes = const [],
    List<DepthNote>? fallbackExtraNotes,
    List<ChatMessage> trailing = const [],
    int? modelContextTokens,
    SamplingParameters? sampling,
    int defaultReplyTokens = 1024,
    int? maxRequestBytes,
    bool throwOnExceeded = true,
    TextTokenCounter counter = const EstimatedTextTokenCounter(),
    String imageModelId = '',
  }) {
    final sorted = injections.indexed.toList()
      ..sort((a, b) {
        final order = a.$2.order.compareTo(b.$2.order);
        return order == 0 ? a.$1.compareTo(b.$1) : order;
      });
    List<ChatMessage> at(NyxPromptPosition position) => [
      for (final (_, item) in sorted)
        if (item.position == position)
          ChatMessage(
            role: ChatMessageRole.values.byName(item.role),
            content: item.content,
          ),
    ];
    final before = at(NyxPromptPosition.beforePrompt);
    final after = at(NyxPromptPosition.afterPrompt);
    final examplesTop = at(NyxPromptPosition.examplesTop);
    final examplesBottom = at(NyxPromptPosition.examplesBottom);
    final lore = compiled.lore;
    final merged = ChatTurnPlan(
      messages: compiled.messages,
      userText: compiled.userText,
      pins: compiled.pins,
      preset: compiled.preset,
      lore: ActivatedLore(
        before: lore.before,
        after: lore.after,
        examplesTop: [
          ...lore.examplesTop,
          for (final item in examplesTop) item.content,
        ],
        examplesBottom: [
          ...lore.examplesBottom,
          for (final item in examplesBottom) item.content,
        ],
        beforeAuthorNote: lore.beforeAuthorNote,
        afterAuthorNote: lore.afterAuthorNote,
        outlets: lore.outlets,
        atDepth: lore.atDepth,
      ),
      timing: compiled.timing,
      unappliedTokenBudgetBookIds: compiled.unappliedTokenBudgetBookIds,
      rules: compiled.rules,
    );
    final assembled = assembleBudgetedChatTurnRequest(
      session: session,
      compiled: merged,
      dryRun: dryRun,
      promptVariables: promptVariables,
      memoryNote: memoryNote,
      recall: recall,
      extraSystemText: extraSystemText,
      extraNotes: extraNotes,
      fallbackExtraNotes: fallbackExtraNotes,
      trailing: [...before, ...after, ...trailing],
      modelContextTokens: modelContextTokens,
      sampling: sampling,
      defaultReplyTokens: defaultReplyTokens,
      maxRequestBytes: maxRequestBytes,
      throwOnExceeded: throwOnExceeded,
      counter: counter,
      imageModelId: imageModelId,
    );
    return ChatAssembledRequest(
      messages: [
        ...before,
        ...assembled.messages.take(
          assembled.messages.length -
              before.length -
              after.length -
              trailing.length,
        ),
        ...after,
        ...trailing,
      ],
      estimatedTokens: assembled.estimatedTokens,
      contentTokens: assembled.contentTokens,
      contentTokensExact: assembled.contentTokensExact,
      keptHistoryMessages: assembled.keptHistoryMessages,
      droppedHistoryMessages: assembled.droppedHistoryMessages,
      droppedExampleBlocks: assembled.droppedExampleBlocks,
      contextTokens: assembled.contextTokens,
      budgetExceeded: assembled.budgetExceeded,
    );
  }

  Future<
    ({
      ChatPromptVariables variables,
      DepthNote? memoryNote,
      MemoryRecallCandidates? recall,
      String? extraSystemText,
      List<DepthNote> extraNotes,
      List<DepthNote>? fallbackExtraNotes,
      List<NyxPromptInjection> injections,
    })
  >
  _loadPromptInputs(
    ChatSession session,
    ChatGenerationAttempt attempt, {
    ChatPromptDryRun? dryRun,
    required bool Function() isCurrent,
    bool includeNativePlugins = true,
    bool includeNativeRuleGenerations = false,
  }) async {
    if (!isCurrent()) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
    final native = includeNativePlugins && session.id == model.sessionId;
    final endTurn = native
        ? model._beginNativePluginTurn?.call(
            NyxPluginTurnContext(
              userText: attempt.text,
              generationMode: attempt.promptMode.externalName,
              messageCount: session.worldbookMessageCountFor(
                ChatTurn(
                  id: attempt.retryId ?? '__pending-resources__',
                  userText: attempt.text,
                ),
              ),
            ),
            isCurrent,
          )
        : null;
    late final VariableValues nativeVariables;
    late final List<String> nativePrompts;
    late final List<NyxPromptInjection> nativeInjections;
    try {
      nativeVariables = VariableValues(
        native ? model._nativePluginVariables?.call() ?? const {} : const {},
      );
      nativePrompts = List<String>.unmodifiable(
        native
            ? await model._nativePluginPrompts?.call() ?? const []
            : const [],
      );
      if (!isCurrent()) {
        throw const ChatFailure(ChatFailureKind.interrupted);
      }
      nativeInjections = List<NyxPromptInjection>.unmodifiable(
        native ? model._nativePluginInjections?.call() ?? const [] : const [],
      );
      if (kDebugMode && native) {
        unawaited(
          writeTakeoverDebug(name: 'nyx-injection-debug.json', {
            'sessionId': session.id,
            'injected': nativeInjections.length,
            'injectionKeys': [for (final item in nativeInjections) item.key],
            'promptFragments': nativePrompts.length,
            'samples': nativePrompts,
            'activePlugins': model._debugActivePlugins?.call() ?? const [],
          }),
        );
      }
      if (native) {
        model._nativePromptSnapshots[attempt] = nativeInjections;
      }
    } finally {
      endTurn?.call();
    }
    if (!isCurrent()) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
    final memory = loadChatMemoryNote(
      model._memory,
      session.id,
      characterId: session.promptCharacter.id,
    );
    final recall = loadChatMemoryRecall(
      repository: model._memory,
      indexer: model._memoryVectors,
      session: session,
      currentInput: attempt.text,
    );
    final shared = await model._variables.load(session);
    final note = await memory;
    List<TableDocument> tableDocuments = const [];
    try {
      tableDocuments = await model._tables?.listTables(session.id) ?? const [];
    } on MissingPluginException {
      // Unit tests and unsupported runtimes may not have a SQLite plugin.
    } on SqliteStoreException {
      // A local store failure must not prevent ordinary chat.
    } on TableRepositoryException {
      // Invalid, damaged or unavailable table data contributes nothing.
    } on UnsupportedError {
      // Unsupported storage contributes nothing.
    } catch (_) {
      // Repository-specific failures also degrade to an empty table set.
    }
    final tableMessages = session.messageStream;
    final activeSwipesByMessageId = <String, int>{
      for (final message in tableMessages.messages)
        if (!message.hidden) message.id: message.swipeId,
    };
    // 新候选尚未加入消息流；重试和重 roll 不注入被替换回复的表格事实。
    if (!attempt.isContinuation && attempt.retryId != null) {
      for (final link in tableMessages.turnLinks) {
        if (link.state.id == attempt.retryId) {
          activeSwipesByMessageId.remove(link.assistantMessageId);
        }
      }
    }
    final tables = const TablePromptFormatter().format(
      tableDocuments,
      activeSwipesByMessageId: activeSwipesByMessageId,
    );
    var snapshot = ChatVariableView(
      session,
      shared,
    ).snapshot(beforeTurnId: attempt.isContinuation ? null : attempt.retryId);
    if (nativeVariables.entries.isNotEmpty) {
      final address = VariableAddress.chat(session.id);
      snapshot = VariableSnapshot.fromValues(
        revision: snapshot.revision,
        values: {
          ...snapshot.values,
          address: VariableValues({
            ...?snapshot.values[address]?.entries,
            ...nativeVariables.entries,
          }),
        },
      );
    }
    NyxCardPreferences? cardPreferences;
    final nativeCardPreferences = model._nativeCardPreferences;
    if (isCurrent() && nativeCardPreferences != null) {
      try {
        cardPreferences = await nativeCardPreferences(session);
      } catch (_) {
        // 卡片偏好解析失败时回退默认设置，不阻断对话。
      }
    }
    attempt.cardPreferences = cardPreferences;
    ChatRuleEvaluation? ruleEvaluation;
    final ruleRepository = model._rules;
    final nativeCardRules = model._nativeCardRules;
    if (isCurrent() && (ruleRepository != null || nativeCardRules != null)) {
      try {
        final stored = await ruleRepository?.loadPack(session.id);
        if (isCurrent()) {
          // 只有成功确认未配置会话规则时才读取卡片默认；卡片规则必须逐会话授权。
          final pack = stored?.pack ?? await nativeCardRules?.call(session);
          var cardRulesAuthorized = stored != null;
          ChatPluginGrant? cardRuleGrant;
          ChatSessionSettingsToken? cardRuleToken;
          if (stored == null && pack != null && isCurrent()) {
            cardRuleToken = model.captureSettings();
            cardRulesAuthorized =
                cardRuleToken != null &&
                await (model._authorizeNativeCardRules?.call(session, pack) ??
                    Future<bool>.value(false));
            if (cardRulesAuthorized && model.isSettingsCurrent(cardRuleToken)) {
              final digest = sha256
                  .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(pack))))
                  .toString();
              cardRuleGrant = ChatPluginGrant(
                id: 'nyx-card-rules',
                digest: digest,
                capabilities: const {'card.rules'},
              );
            } else {
              cardRulesAuthorized = false;
            }
          }
          bool cardRuleAuthorizationCurrent() =>
              cardRulesAuthorized &&
              (cardRuleGrant == null ||
                  (cardRuleToken != null &&
                      model.isPluginGrantActive(cardRuleToken, cardRuleGrant)));
          if (pack != null && cardRuleAuthorizationCurrent() && isCurrent()) {
            final targetTurn = attempt.retryId == null
                ? null
                : session.turns
                      .where((turn) => turn.id == attempt.retryId)
                      .firstOrNull;
            ruleEvaluation = ChatRuleEvaluation.beforeSend(
              pack: pack,
              session: session,
              snapshot: snapshot,
              text: attempt.text,
              swipeIndex: targetTurn?.selectedReply ?? 0,
              totalPromptBudget: cardPreferences?.promptBudgetTokens,
              isAuthorized: stored != null
                  ? null
                  : cardRuleAuthorizationCurrent,
            );
          }
        }
      } on MissingPluginException {
        // Missing sqflite in tests degrades to ordinary prompt assembly.
      } on SqliteStoreException {
        // A local store failure must not prevent ordinary chat.
      } on UnsupportedError {
        // Unsupported storage contributes nothing.
      } catch (_) {
        // Invalid or unavailable rule data is ignored for this attempt.
      }
    }
    attempt.nativeRules = ruleEvaluation;
    final notices = <String>[...?ruleEvaluation?.before.notices];
    final ruleGeneratedPrompts = <String>[];
    if (includeNativeRuleGenerations &&
        dryRun == null &&
        ruleEvaluation != null &&
        ruleEvaluation.before.blockedSendReason == null &&
        ruleEvaluation.before.generationRequests.isNotEmpty &&
        isCurrent()) {
      final generated = await model._executeRuleGenerationRequests(
        session,
        ruleEvaluation.before.generationRequests,
        expectedRevision: session.revision,
        flushDirty: false,
        isCurrent: () => isCurrent() && ruleEvaluation!.isAuthorized,
      );
      if (!isCurrent()) {
        throw const ChatFailure(ChatFailureKind.interrupted);
      }
      notices.addAll(generated.notices);
      var budgetRemaining = 16384;
      for (final item in generated.results) {
        if (budgetRemaining <= 0) break;
        final text = item.text.length > budgetRemaining
            ? item.text.substring(0, budgetRemaining)
            : item.text;
        if (text.isNotEmpty) {
          ruleGeneratedPrompts.add(text);
          budgetRemaining -= text.length;
        }
      }
    }
    if (notices.isNotEmpty) {
      model._publishNativeRuleNotices(session, notices);
    }
    final precedence =
        cardPreferences?.promptPrecedence ??
        NyxCardPromptPrecedence.pluginsFirst;
    final orderedInjections = _orderInjections(nativeInjections, precedence);
    final hasGuidance =
        attempt.isRegeneration &&
        attempt.guidance != null &&
        attempt.guidance!.isNotEmpty;
    final hasGuidanceSource =
        hasGuidance && attempt.guidanceSourceReply != null;
    List<DepthNote> buildExtraNotes({required bool includeGuidanceSource}) => [
      ...tables.depthNotes,
      ...?ruleEvaluation?.depthNotes,
      if (hasGuidance)
        (
          depth: 0,
          order: 950,
          role: PromptRole.system,
          text: includeGuidanceSource && attempt.guidanceSourceReply != null
              ? '【本轮重写意见】\n'
                    '以下是上一版待改写的回复（仅供修改参考，请勿原样复述）：\n'
                    '${attempt.guidanceSourceReply!}\n\n'
                    '请保留当前剧情上下文，严格按以下修改要求重新生成本轮回复：\n'
                    '${attempt.guidance!}'
              : '【本轮重写意见】请保留当前剧情上下文，按以下要求重新生成本轮回复：\n'
                    '${attempt.guidance!}',
        ),
      for (final injection in orderedInjections)
        if (injection.position == NyxPromptPosition.inChat)
          (
            depth: injection.depth,
            order: injection.order,
            role: PromptRole.values.byName(injection.role),
            text: injection.content,
          ),
    ];
    return (
      variables: ChatPromptVariables(
        snapshot:
            ruleEvaluation?.promptSnapshot(snapshot, session.id) ?? snapshot,
        sessionId: session.id,
        characterId: session.promptCharacter.id,
        context: dryRun?.macros ?? session.macros,
      ),
      memoryNote: note,
      recall: await recall,
      injections: orderedInjections,
      extraSystemText: _systemPromptContributions(
        tables,
        ruleEvaluation,
        nativePrompts,
        ruleGeneratedPrompts: ruleGeneratedPrompts,
        precedence: precedence,
      ),
      extraNotes: buildExtraNotes(includeGuidanceSource: true),
      fallbackExtraNotes: hasGuidanceSource
          ? buildExtraNotes(includeGuidanceSource: false)
          : null,
    );
  }

  List<NyxPromptInjection> _orderInjections(
    List<NyxPromptInjection> injections,
    NyxCardPromptPrecedence precedence,
  ) {
    if (injections.length <= 1 ||
        precedence == NyxCardPromptPrecedence.pluginsFirst) {
      return injections;
    }
    final card = <NyxPromptInjection>[];
    final others = <NyxPromptInjection>[];
    for (final item in injections) {
      if (item.sourcePluginId?.startsWith('nyx-card-script-') == true) {
        card.add(item);
      } else {
        others.add(item);
      }
    }
    return [...card, ...others];
  }

  String? _systemPromptContributions(
    TablePromptContribution tables,
    ChatRuleEvaluation? rules,
    List<String> nativePrompts, {
    List<String> ruleGeneratedPrompts = const [],
    NyxCardPromptPrecedence precedence = NyxCardPromptPrecedence.pluginsFirst,
  }) {
    final before = rules?.systemText(RulePromptPosition.beforeSystem);
    final after = rules?.systemText(RulePromptPosition.afterSystem);
    final contributions = precedence == NyxCardPromptPrecedence.cardFirst
        ? [
            if (before != null && before.trim().isNotEmpty) before,
            if (after != null && after.trim().isNotEmpty) after,
            ...ruleGeneratedPrompts.where((text) => text.trim().isNotEmpty),
            if (tables.systemText.trim().isNotEmpty) tables.systemText,
            ...nativePrompts.where((text) => text.trim().isNotEmpty),
          ]
        : [
            if (before != null && before.trim().isNotEmpty) before,
            if (tables.systemText.trim().isNotEmpty) tables.systemText,
            if (after != null && after.trim().isNotEmpty) after,
            ...ruleGeneratedPrompts.where((text) => text.trim().isNotEmpty),
            ...nativePrompts.where((text) => text.trim().isNotEmpty),
          ];
    return contributions.isEmpty ? null : contributions.join('\n');
  }

  Future<ChatTurnPlan> _compileResources(
    ChatSession session,
    ChatGenerationAttempt attempt,
    ChatTurn? previous, {
    ChatPromptDryRun? dryRun,
    required ChatPromptVariables promptVariables,
    bool includeUserInput = true,
    bool allowNativeWorldbookTakeover = true,
    int? maxChatHistory,
    WorldbookTokenizer? tokenizer,
  }) async {
    final compile = await _prepareResourceCompiler(
      session,
      attempt,
      previous,
      dryRun: dryRun,
      promptVariables: promptVariables,
      includeUserInput: includeUserInput,
      allowNativeWorldbookTakeover: allowNativeWorldbookTakeover,
      maxChatHistory: maxChatHistory,
    );
    return compile(tokenizer);
  }

  /// 冻结本轮历史、资源目录和计时起点，每个候选只替换精确分词器。
  Future<Future<ChatTurnPlan> Function(WorldbookTokenizer?)>
  _prepareResourceCompiler(
    ChatSession session,
    ChatGenerationAttempt attempt,
    ChatTurn? previous, {
    ChatPromptDryRun? dryRun,
    required ChatPromptVariables promptVariables,
    required bool includeUserInput,
    bool allowNativeWorldbookTakeover = true,
    int? maxChatHistory,
  }) async {
    final handlesWorldbooks =
        allowNativeWorldbookTakeover &&
        (model._cardRuntimeHandlesWorldbooks?.call() ?? false);
    final handlesRegex = model._cardRuntimeHandlesRegex?.call() ?? false;
    final rewriter = handlesRegex
        ? model._cardRuntimeTextRewriter?.call()
        : null;
    if (kDebugMode) {
      debugPrint(
        'NYX_TAKEOVER worldbooks=$handlesWorldbooks regex=$handlesRegex '
        'rewriter=${rewriter != null}',
      );
      unawaited(
        writeTakeoverDebug({
          'sessionId': session.id,
          'worldbooks': handlesWorldbooks,
          'regex': handlesRegex,
          'rewriter': rewriter != null,
          'activePlugins': model._debugActivePlugins?.call() ?? const [],
          'grants': [
            for (final grant in session.pluginGrants)
              {
                'id': grant.id,
                'digest': grant.digest,
                'active': switch (model.captureSettings()) {
                  final token? => model.isPluginGrantActive(token, grant),
                  null => false,
                },
              },
          ],
        }),
      );
    }
    Future<List<String>> Function(
      List<({String text, String placement, int? depth})>,
      String,
    )?
    regexRewrite;
    if (rewriter != null) {
      regexRewrite = (texts, stage) =>
          rewriter.rewriteTexts(texts, stage: stage);
    }
    final messageBoundary = ChatTurn(
      id: previous?.id ?? '__pending-resources__',
      userText: attempt.text,
    );
    final history = session.historyFor(
      messageBoundary,
      variables: promptVariables.macros,
      templateVariables: promptVariables.template,
    );
    if (attempt.images.isNotEmpty && history.isNotEmpty) {
      final last = history.last;
      history[history.length - 1] = ChatMessage(
        role: last.role,
        content: last.content,
        images: attempt.images,
        sourceMessageId: last.sourceMessageId,
      );
    }
    final prior = history.take(history.length - 1).toList(growable: false);
    final trimmedPrior =
        maxChatHistory == null || prior.length <= maxChatHistory
        ? prior
        : maxChatHistory <= 0
        ? const <ChatMessage>[]
        : prior.sublist(prior.length - maxChatHistory);
    final messages = includeUserInput
        ? [...trimmedPrior, history.last]
        : trimmedPrior;
    if (attempt.assistantOnly && messages.isEmpty) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    final messageCount = messages.length;
    var seed = messageCount;
    for (final unit in session.id.codeUnits) {
      seed = (seed * 31 + unit) & 0x7fffffff;
    }
    var selection = session.resources;
    final pins = (attempt.isRetry || attempt.isContinuation)
        ? previous?.resourcePins ?? const []
        : null;
    final timing =
        session.worldbookTiming?.forTurn(
          attempt.isContinuation ? null : attempt.retryId,
        ) ??
        const WorldbookTimingState.empty();
    final worldbookSettings = session.worldbookSettings.effective;
    final macros = dryRun?.macros ?? session.macros;
    Future<ChatTurnPlan> plan(
      WorldbookTokenizer? tokenizer, {
      required ResourceCatalogSnapshot catalog,
      required ChatResourceSelection selection,
    }) async {
      final compiled = await model._planner.plan(
        catalog: catalog,
        selection: selection,
        messages: messages,
        retryPins: pins,
        generationMode: attempt.promptMode,
        rewriteUserMessage: attempt.mode == ChatGenerationMode.send,
        hasCurrentUserMessage: includeUserInput,
        handlesWorldbooks: handlesWorldbooks,
        handlesRegex: handlesRegex,
        regexRewrite: regexRewrite,
        character: session.promptCharacter,
        timing: timing,
        messageCount: messageCount,
        worldbookSettings: worldbookSettings,
        random: dryRun?.worldbookRandom ?? Random(seed),
        macros: macros,
        promptVariables: promptVariables,
        tokenizer: tokenizer,
      );
      if (rewriter == null || compiled.rules.isNotEmpty) return compiled;
      return ChatTurnPlan(
        messages: compiled.messages,
        userText: compiled.userText,
        pins: compiled.pins,
        preset: compiled.preset,
        lore: compiled.lore,
        timing: compiled.timing,
        unappliedTokenBudgetBookIds: compiled.unappliedTokenBudgetBookIds,
        rules: [_nativeRegexReplyTrigger],
      );
    }

    Future<ChatTurnPlan> plain(WorldbookTokenizer? tokenizer) async =>
        rewriter == null
        ? ChatTurnPlan.plain(messages)
        : plan(
            tokenizer,
            catalog: ResourceCatalogSnapshot(),
            selection: const ChatResourceSelection.empty(),
          );
    if (pins != null && pins.isEmpty) return plain;
    ResourceCatalogSnapshot catalog;
    try {
      if (model.resources == null) {
        if (selection.presetMode == ChatPresetMode.selected ||
            selection.worldbookIds.isNotEmpty ||
            selection.regexRuleIds.isNotEmpty ||
            selection.usesPresetRegex ||
            (pins?.isNotEmpty ?? false)) {
          throw const ChatResourceCompileException(
            ChatResourceCompileFailureKind.missing,
            'Resource catalog unavailable',
          );
        }
        return plain;
      }
      // Project only the preset this attempt resolves. A retry without a
      // preset pin must not fall back to the shared default; the planner still
      // validates every pin and revision after this detached projection.
      final presetId = pins != null
          ? pins.where((pin) => pin.kind == ResourceKind.preset).firstOrNull?.id
          : selection.presetMode == ChatPresetMode.selected
          ? selection.presetId
          : null;
      catalog = await model.resources!.loadForCharacter(
        characterId: session.promptCharacter.id,
        presetId: presetId,
        useDefaultPreset:
            pins == null && selection.presetMode == ChatPresetMode.inherit,
        generationMode: attempt.promptMode,
      );
      final bodies = selection.bodyOverrides;
      final activePresetId =
          pins == null && selection.presetMode == ChatPresetMode.inherit
          ? catalog.defaultPresetId
          : presetId;
      if (bodies != null &&
          bodies.presets.any((item) => item.id == activePresetId)) {
        // This detached selection is request-only. The preset owner merges its
        // archived edits before projecting this speaker and generation mode.
        selection = selection.withBodies(
          await model.resources!.projectForCharacter(
            bodies,
            characterId: session.promptCharacter.id,
            presetId: activePresetId,
            useDefaultPreset: false,
            generationMode: attempt.promptMode,
          ),
        );
      }
    } on ChatResourceCompileException {
      rethrow;
    } catch (_) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.missing,
        'Resource catalog unavailable',
      );
    }
    return (tokenizer) =>
        plan(tokenizer, catalog: catalog, selection: selection);
  }

  ChatPromptPreviewRequest? capturePromptPreview() {
    if (!model.canPreviewPrompt) return null;
    final live = model.currentSession!;
    final detached = ChatSession.fromSnapshot(live.snapshot())
      ..persona = live.persona;
    final retry = model.retryableTurn;
    final previous =
        retry != null &&
            live.restoredTurnId == retry.id &&
            live.draft.trim() == retry.userText.trim()
        ? detached.turns.last
        : null;
    return ChatPromptPreviewRequest(
      session: detached,
      settings: model.captureSettings()!,
      epoch: ++model._previewEpoch,
      generationEpoch: model._generationEpoch,
      images: model.draftImages,
      draftRevision: live.draftRevision,
      previous: previous,
    );
  }

  bool isPromptPreviewCurrent(ChatPromptPreviewRequest request) =>
      model.isSettingsCurrent(request.settings) &&
      request.epoch == model._previewEpoch &&
      request.generationEpoch == model._generationEpoch &&
      model.canPreviewPrompt &&
      model.currentSession!.revision == request.session.revision &&
      model.currentSession!.draftRevision == request.draftRevision &&
      model.currentSession!.persona == request.session.persona &&
      model.draft == request.session.draft;

  void cancelPromptPreview(ChatPromptPreviewRequest request) {
    if (!model._disposed && request.epoch == model._previewEpoch) {
      model._previewEpoch++;
    }
  }

  /// 立即废弃旧预览；宿主也会在页面构建时替换，因此延后通知监听者。
  void invalidateNativePluginInputs() {
    if (model._disposed) return;
    model._previewEpoch++;
    scheduleMicrotask(model._notify);
  }

  Future<ChatPromptPreview?> previewCurrentRequest(
    ChatPromptPreviewRequest request,
  ) async {
    try {
      return await _previewCurrentRequest(request);
    } on ChatFailure catch (failure) {
      if (failure.kind == ChatFailureKind.interrupted &&
          !isPromptPreviewCurrent(request)) {
        return null;
      }
      rethrow;
    }
  }

  Future<ChatPromptPreview?> _previewCurrentRequest(
    ChatPromptPreviewRequest request,
  ) async {
    if (!isPromptPreviewCurrent(request)) return null;
    final session = request.session;
    final attempt = ChatGenerationAttempt(
      session: session,
      images: request.images,
      text: request.previous?.userText ?? session.draft.trim(),
      retryId: request.previous?.id,
      mode: request.previous == null
          ? ChatGenerationMode.send
          : ChatGenerationMode.retry,
    );
    final inputs = await _loadPromptInputs(
      session,
      attempt,
      dryRun: request.dryRun,
      isCurrent: () => isPromptPreviewCurrent(request),
    );
    if (!isPromptPreviewCurrent(request)) return null;
    // 只读解析与生成相同的候选，仅用于真实分词，不写回轮询游标。
    WorldbookTokenizer? contentTokenizer;
    var imageModelId = '';
    try {
      final configuration = await model._modelSelection.loadConfiguration();
      if (!isPromptPreviewCurrent(request)) return null;
      final allocation = model._modelSelection.allocate(
        configuration,
        session: session,
        target: request.previous?.routing?.target,
        retry: request.previous?.routing,
      );
      contentTokenizer =
          allocation?.plan.candidates.firstOrNull?.worldbookTokenizer;
      imageModelId =
          allocation?.plan.candidates.firstOrNull?.connection.modelId ?? '';
    } on Object {
      // 读取失败时预览仍以保守估算给出统计。
    }
    if (!isPromptPreviewCurrent(request)) return null;
    final compiled = await _compileResources(
      session,
      attempt,
      request.previous,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
      tokenizer: contentTokenizer,
    );
    if (!isPromptPreviewCurrent(request)) return null;
    final presetSampling = model._modelSelection.resolveSampling(
      compiled.preset?.sampling,
    );
    final baseSampling =
        attempt.cardPreferences?.applySamplingDefaults(presetSampling) ??
        presetSampling;
    final previewSampling =
        request.previous?.sampling ??
        (request.previous == null
            ? session.samplingOverrides.apply(baseSampling)
            : baseSampling);
    final contextBudgetReader = model._connections;
    int? modelContextTokens;
    if (compiled.preset?.contextTokens == null) {
      try {
        final config = await contextBudgetReader.loadConfiguration();
        modelContextTokens = config.effectiveContextTokensFor(
          session.modelTarget,
        );
      } on ModelConfigurationFailure {
        // The read-only preview remains available with the limits it knows.
      }
      if (!isPromptPreviewCurrent(request)) return null;
    }
    final assembled = _assembleNativeRequest(
      session: session,
      compiled: compiled,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
      memoryNote: inputs.memoryNote,
      recall: inputs.recall,
      extraSystemText: inputs.extraSystemText,
      extraNotes: inputs.extraNotes,
      fallbackExtraNotes: inputs.fallbackExtraNotes,
      injections: inputs.injections,
      modelContextTokens: modelContextTokens,
      sampling: previewSampling,
      defaultReplyTokens: model._defaultMaxTokens,
      maxRequestBytes: model._maxRequestBytes,
      throwOnExceeded: false,
      counter: chatTokenCounter(contentTokenizer),
      imageModelId: imageModelId,
    );
    final result = ChatPromptPreview.fromMessages(
      assembled.messages,
      isRetry: request.previous != null,
      assembled: assembled,
    );
    return isPromptPreviewCurrent(request) ? result : null;
  }
}
