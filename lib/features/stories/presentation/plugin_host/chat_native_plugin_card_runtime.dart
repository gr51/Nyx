// 正则规则、资源快照与覆盖、导出器、角色卡运行时挂载、提示词贡献与网络代理。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginCardRuntime on ChatNativePluginHost {
  Future<Map<String, Object?>> _hostReadRegexRules(
    NyxPluginAccess access,
  ) async {
    _require(access, 'resources.read');
    final session = model.currentSession!;
    final selection = session.resources;
    final revision = session.revision;
    final repository = model.resources;
    if (repository == null) throw UnsupportedError('当前聊天未提供资源目录');
    final List<RegexRule> effectiveRules;
    if (repository is ResourceCatalogQueryRepository) {
      final baseRules =
          (await (repository as ResourceCatalogQueryRepository).loadByKind(
            ResourceKind.regex,
          )).whereType<RegexRule>().toList(growable: false);
      _check(access);
      effectiveRules = selection
          .effectiveCatalog(ResourceCatalogSnapshot(regexRules: baseRules))
          .regexRules;
    } else {
      final catalog = await _loadResources(access, selection);
      effectiveRules = catalog.regexRules;
    }
    _checkRegexRevision(access, session, selection, revision);
    final privateRules =
        selection.bodyOverrides?.regexRules ?? const <RegexRule>[];
    final rules = {for (final rule in effectiveRules) rule.id: rule};
    return {
      'revision': revision,
      'rules': [
        for (final rule in privateRules)
          if (rules.containsKey(rule.id))
            RegexRuleMapper.encode(rules.remove(rule.id)!),
        for (final rule in rules.values) RegexRuleMapper.encode(rule),
      ],
    };
  }

  Future<void> _hostReplaceRegexRules(
    NyxPluginAccess access,
    List<Map<String, Object?>> rules, {
    required int expectedRevision,
  }) async {
    _require(access, 'resources.write');
    if (expectedRevision < 0 ||
        expectedRevision > ResourceCatalogLimits.revision ||
        rules.length > ResourceCatalogLimits.resourcesPerKind) {
      throw ArgumentError('会话正则替换修订或数量无效');
    }
    final decoded = <RegexRule>[];
    final ids = <String>{};
    for (final value in rules) {
      final rule = RegexRuleMapper.decode(value);
      ResourceCatalogMapper.validateResource(rule);
      if (rule.pattern.length > ResourceCatalogLimits.pattern ||
          rule.replacement.length > ResourceCatalogLimits.replacement ||
          rule.trimStrings.length > ResourceCatalogLimits.trimStrings ||
          rule.trimStrings.any(
            (trim) => trim.length > ResourceCatalogLimits.trimString,
          )) {
        throw ArgumentError('会话正则字段超出长度限制');
      }
      if (!ids.add(rule.id)) throw ArgumentError('会话正则 ID 重复');
      decoded.add(rule);
    }
    final session = model.currentSession!;
    final previous = session.resources;
    _checkRegexRevision(access, session, previous, expectedRevision);
    final token = model.captureSettings();
    if (token == null || token.sessionId != sessionId) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    final catalog = await _loadResources(
      access,
      previous,
      includeOverrides: false,
    );
    _checkRegexRevision(access, session, previous, expectedRevision);
    final otherIds = {
      for (final kind in ResourceKind.values)
        if (kind != ResourceKind.regex)
          for (final resource in catalog.resources(kind)) resource.id,
      for (final preset in previous.bodyOverrides?.presets ?? const <Preset>[])
        preset.id,
      for (final worldbook
          in previous.bodyOverrides?.worldbooks ?? const <Worldbook>[])
        worldbook.id,
    };
    if (ids.any(otherIds.contains)) {
      throw ArgumentError('会话正则 ID 与其他资源冲突');
    }
    final previousRevision = previous.bodyOverrides?.revision ?? 0;
    final bodyRevision =
        (catalog.revision > previousRevision
            ? catalog.revision
            : previousRevision) +
        1;
    if (bodyRevision > ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final bodies = (previous.bodyOverrides ?? ResourceCatalogSnapshot())
        .copyWith(
          revision: bodyRevision,
          regexRules: [
            for (final rule in decoded) rule.withRevision(bodyRevision),
          ],
        );
    ResourceCatalogMapper.validate(bodies);
    final hidden = previous.hiddenResourceIds.toSet()..removeAll(ids);
    for (final rule in [
      ...catalog.regexRules,
      ...?previous.bodyOverrides?.regexRules,
    ]) {
      if (!ids.contains(rule.id)) hidden.add(rule.id);
    }
    final selected = previous.regexRuleIds.toSet();
    final selection = previous
        .withBodies(bodies, hiddenResourceIds: hidden)
        .withIds(ResourceKind.regex, [
          for (final rule in decoded)
            if (selected.contains(rule.id)) rule.id,
        ]);
    try {
      await model.commitCardResourceSelection(
        token,
        selection,
        expectedRevision: expectedRevision,
        isCurrent: () {
          _check(access);
          return identical(model.currentSession, session) &&
              model.isSettingsCurrent(token);
        },
      );
    } on StateError {
      _checkRegexRevision(access, session, previous, expectedRevision);
      rethrow;
    }
    _check(access);
  }

  void _checkRegexRevision(
    NyxPluginAccess access,
    ChatSession session,
    ChatResourceSelection selection,
    int expectedRevision,
  ) {
    _check(access);
    if (session.revision != expectedRevision ||
        session.resources != selection) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
  }

  Future<NyxPluginResourceSnapshot> _hostReadResources(
    NyxPluginAccess access,
  ) async {
    _require(access, 'resources.read');
    final selection = model.currentSession!.resources;
    final catalog = await _loadResources(access, selection);
    _check(access);
    if (model.currentSession!.resources != selection) {
      throw StateError('当前会话资源已变化');
    }
    final binding = catalog.worldbookBindingForCharacter(
      model.currentSession!.promptCharacter.id,
      legacyPrimaryId: selection.characterWorldbookId,
    );
    final activeRegexIds = selection.effectiveRegexIds(catalog);
    final rulesById = {for (final rule in catalog.regexRules) rule.id: rule};
    final activeWorldbooks = {
      ...catalog.defaultWorldbookIds,
      ?binding.primaryId,
      ...binding.additionalIds,
      ...selection.worldbookIds,
    };
    return NyxPluginResourceSnapshot(
      worldbookEntries: [
        for (final book in catalog.worldbooks.where(
          (item) => activeWorldbooks.contains(item.id),
        ))
          for (final entry in book.entries)
            {
              'id': entry.id,
              'name': entry.name,
              'content': entry.content,
              'worldbookId': book.id,
              'revision': book.revision,
              'keys': entry.keys,
              'secondaryKeys': entry.secondaryKeys,
              'enabled': entry.enabled,
              'constant': entry.constant,
              'position': entry.position.name,
              'depth': entry.depth,
              'order': entry.order,
              'role': entry.role.name,
            },
      ],
      regexState: {
        'ruleIds': activeRegexIds,
        'rules': [
          for (final id in activeRegexIds)
            if (rulesById[id] case final rule?)
              {
                'id': rule.id,
                'name': rule.name,
                'pattern': rule.pattern,
                'replacement': rule.replacement,
                'enabled': rule.enabled,
                'revision': rule.revision,
                'scope': rule.scope.name,
                'placements': [
                  for (final placement in rule.placements) placement.name,
                ],
                'minDepth': rule.minDepth,
                'maxDepth': rule.maxDepth,
                'runOnEdit': rule.runOnEdit,
              },
        ],
      },
    );
  }

  Future<ResourceCatalogSnapshot> _loadResources(
    NyxPluginAccess access,
    ChatResourceSelection selection, {
    bool includeOverrides = true,
  }) async {
    _check(access);
    final repository = model.resources;
    if (repository == null) throw UnsupportedError('当前聊天未提供资源目录');
    final session = model.currentSession!;
    final snapshot = await repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(access);
    if (!includeOverrides) return snapshot;
    final merged = selection.effectiveCatalog(snapshot);
    final activeId = selection.presetMode == ChatPresetMode.inherit
        ? merged.defaultPresetId
        : selection.presetId;
    if (!(selection.bodyOverrides?.presets.any((item) => item.id == activeId) ??
        false)) {
      return merged;
    }
    return merged.copyWith(
      presets: [
        for (final item in merged.presets)
          if (item.id == activeId)
            projectPresetForOwner(item, ownerId: session.promptCharacter.id)
          else
            item,
      ],
    );
  }

  Future<void> _hostRequestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  ) async {
    _require(access, 'resources.write');
    if (model.resources == null) throw UnsupportedError('当前聊天未提供资源目录');
    final token = model.captureSettings();
    if (token == null || token.sessionId != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final session = model.currentSession!;
    final expectedRevision = session.revision;
    final previous = session.resources;
    var selection = previous;
    for (final entry in overrides.entries) {
      switch (entry.key) {
        case 'worldbookIds':
          selection = selection.withIds(
            ResourceKind.worldbook,
            _stringIds(entry.value),
          );
        case 'regexRuleIds':
          selection = selection.withIds(
            ResourceKind.regex,
            _stringIds(entry.value),
          );
        case 'characterWorldbookId':
          selection = selection.withCharacterWorldbook(entry.value as String?);
        case 'presetId':
          selection = selection.withPreset(
            entry.value == null ? ChatPresetMode.none : ChatPresetMode.selected,
            entry.value as String?,
          );
        default:
          throw FormatException('不支持的会话资源覆盖：${entry.key}');
      }
    }
    final catalog = await _loadResources(access, selection);
    _check(access);
    if (!model.isSettingsCurrent(token) || session.resources != previous) {
      throw StateError('当前会话资源已变化');
    }
    if (selection.worldbookIds.any(
          (id) => !catalog.worldbooks.any((book) => book.id == id),
        ) ||
        (selection.characterWorldbookId != null &&
            !catalog.worldbooks.any(
              (book) => book.id == selection.characterWorldbookId,
            )) ||
        selection.regexRuleIds.any(
          (id) => !catalog.regexRules.any((rule) => rule.id == id),
        ) ||
        (selection.presetId != null &&
            !catalog.presets.any(
              (preset) => preset.id == selection.presetId,
            ))) {
      throw StateError('会话资源覆盖引用了不可用的资源');
    }
    await model.commitCardResourceSelection(
      token,
      selection,
      expectedRevision: expectedRevision,
      isCurrent: () {
        _check(access);
        return model.isSettingsCurrent(token) &&
            identical(model.currentSession, session);
      },
    );
    _check(access);
  }

  List<String> _stringIds(Object? value) {
    if (value is! List || value.any((item) => item is! String)) {
      throw const FormatException('资源 ID 列表无效');
    }
    return value.cast<String>();
  }

  /// 运行插件导出器并交给系统另存；返回 false 表示用户取消或会话已变化。
  Future<bool> _hostRunExporter(NyxExporter exporter) async {
    final token = model.captureSettings();
    final session = model.currentSession;
    if (token == null || session == null) return false;
    final revision = session.revision;
    bool current() =>
        isCurrent &&
        model.isSettingsCurrent(token) &&
        model.canChangeModel &&
        model.currentSession?.revision == revision &&
        registry.exporters.any((entry) => identical(entry.value, exporter));
    if (!current()) return false;
    final List<int> bytes;
    if (exporter is NyxConversationExporter && exporter.includeConversation) {
      final snapshot = session.snapshot();
      final userName = session.persona?.name ?? 'User';
      final document = await compute(ChatExportDocument.encode, (
        snapshot: snapshot,
        userName: userName,
      ));
      if (!current()) return false;
      bytes = await exporter.exportConversation(document, isCurrent: current);
    } else {
      bytes = await exporter.export();
    }
    if (!current()) return false;
    final result = await saveLocalDocument(
      suggestedName: exporter.fileName,
      mimeType: exporter.mimeType,
      bytes: Uint8List.fromList(bytes),
    );
    return result == LocalDocumentSaveResult.saved;
  }

  /// 同一注册、运行时与请求只挂载一次；迟到注册、替换或失败后允许重新挂载。

  /// 当前挂载仍有效时返回其注册声明；否则为 null。
  NyxCardRuntimeResolution? _activeCardRuntimeResolution() {
    final attachment = _cardRuntimeAttachment;
    final character = model.currentSession?.character;
    if (!isCurrent ||
        character == null ||
        attachment == null ||
        !attachment.attached ||
        attachment.registrationToken == null ||
        attachment.requestIsCurrent?.call() == false) {
      return null;
    }
    const prefix = 'requires:';
    final requires = character.tags
        .where((tag) => tag.startsWith(prefix))
        .map((tag) => tag.substring(prefix.length).trim())
        .where((id) => id.isNotEmpty)
        .firstOrNull;
    if (attachment.request !=
        (
          cardId: character.id,
          protocol: character.runtimeProtocolId,
          requires: requires,
        )) {
      return null;
    }
    final resolution = registry.cardRuntimeFor(
      NyxCardRuntimeRequest(
        cardId: character.id,
        protocol: character.runtimeProtocolId,
        requires: requires,
      ),
    );
    if (resolution == null ||
        !identical(resolution.runtime, attachment.runtime) ||
        !identical(
          resolution.registrationToken,
          attachment.registrationToken,
        )) {
      return null;
    }
    final context = registry.contextFor(resolution.pluginId);
    final valid =
        context != null &&
        context.isCurrent &&
        context.sessionId == sessionId &&
        _registrationFor(resolution.pluginId)?.release.digest ==
            context.release.digest &&
        (_scriptBindings[resolution.pluginId]?.isDocumentCurrent() ?? true);
    return valid ? resolution : null;
  }

  bool get _hostCardRuntimeHandlesWorldbooks =>
      _activeCardRuntimeResolution()?.handlesWorldbooks ?? false;

  bool get _hostCardRuntimeHandlesRegex =>
      _activeCardRuntimeResolution()?.handlesRegex ?? false;

  List<String> get _hostDebugActivePluginIds =>
      registry.activePluginIds.toList(growable: false);

  NyxCardTextRewriter? get _hostCardRuntimeTextRewriter {
    final resolution = _activeCardRuntimeResolution();
    final runtime = resolution?.runtime;
    if (resolution == null ||
        !resolution.handlesRegex ||
        runtime is! NyxCardTextRewriter) {
      return null;
    }
    final attachment = _cardRuntimeAttachment;
    return _ChatNativeCardTextRewriter(
      runtime as NyxCardTextRewriter,
      isCurrent: () {
        final current = _activeCardRuntimeResolution();
        return identical(_cardRuntimeAttachment, attachment) &&
            current != null &&
            current.handlesRegex &&
            identical(current.runtime, runtime) &&
            identical(current.registrationToken, resolution.registrationToken);
      },
    );
  }

  /// 按卡片协议或显式 requires 交给卡运行时插件；返回所需但未启用的插件 ID。
  Future<String?> _hostAttachCardRuntime(NyxCardRuntimeRequest request) {
    if (!isCurrent) {
      _cardRuntimeAttachment = null;
      return Future.value();
    }
    final resolution = registry.cardRuntimeFor(request);
    final runtime = resolution?.runtime;
    if (runtime == null) {
      _cardRuntimeAttachment = null;
      return Future.value(resolution?.pluginId);
    }
    final registrationToken = resolution?.registrationToken;
    final key = (
      cardId: request.cardId,
      protocol: request.protocol,
      requires: request.requires,
    );
    final existing = _cardRuntimeAttachment;
    if (existing != null &&
        identical(existing.runtime, runtime) &&
        identical(existing.registrationToken, registrationToken) &&
        existing.request == key) {
      return existing.result.future;
    }
    final attachment = _ChatNativeCardRuntimeAttachment(
      runtime,
      registrationToken,
      key,
      requestIsCurrent: request.isCurrent,
    );
    _cardRuntimeAttachment = attachment;
    unawaited(() async {
      try {
        bool requestCurrent() {
          if (!isCurrent ||
              !identical(_cardRuntimeAttachment, attachment) ||
              request.isCurrent?.call() == false ||
              model.currentSession?.character.id != request.cardId ||
              model.currentSession?.character.runtimeProtocolId !=
                  request.protocol) {
            return false;
          }
          final active = registry.cardRuntimeFor(request);
          return identical(active?.runtime, runtime) &&
              identical(active?.registrationToken, registrationToken);
        }

        await runtime.attach(
          NyxCardRuntimeRequest(
            cardId: request.cardId,
            protocol: request.protocol,
            requires: request.requires,
            isCurrent: requestCurrent,
          ),
        );
        attachment.attached = true;
        final current = isCurrent ? registry.cardRuntimeFor(request) : null;
        if (identical(_cardRuntimeAttachment, attachment) &&
            (!identical(current?.runtime, runtime) ||
                !identical(current?.registrationToken, registrationToken))) {
          _cardRuntimeAttachment = null;
        }
        attachment.result.complete(
          current?.runtime == null ? current?.pluginId : null,
        );
      } catch (error, stack) {
        if (identical(_cardRuntimeAttachment, attachment)) {
          _cardRuntimeAttachment = null;
        }
        attachment.result.completeError(error, stack);
      }
    }());
    return attachment.result.future;
  }

  /// 片段依次经过提示词处理器；处理器抛错时沿用上一步结果。
  Future<List<String>> _hostActivePromptContributions() async {
    final turn = _promptTurn;
    bool current() =>
        isCurrent &&
        (turn == null ||
            identical(_promptTurn?.token, turn.token) && turn.isCurrent());
    if (!current()) return const [];
    var fragments = promptInjectionLedger.activeLegacy();
    for (final item in registry.promptProcessors.toList(growable: false)) {
      bool registered() => registry.promptProcessors.any(
        (current) =>
            current.pluginId == item.pluginId &&
            identical(current.value, item.value),
      );
      try {
        if (!current()) return const [];
        if (!registered()) continue;
        final processed = await item.value.process(List.of(fragments));
        if (!current()) return const [];
        if (registered()) fragments = List.unmodifiable(processed);
      } on Object {
        if (!current()) return const [];
        continue;
      }
    }
    return current() ? fragments : const [];
  }

  void _hostConsumeEphemeralPrompts(List<NyxPromptInjection> used) {
    if (!isCurrent) return;
    if (promptInjectionLedger.consumeEphemeral(used)) {
      model.invalidateNativePluginInputs();
    }
  }

  /// 变量已写入会话基础值；保留回调契约，不再叠加旧快照覆盖 变量投影。
  Map<String, Object?> _hostActiveVariables() => const {};

  Future<String?> _hostReadPrompt(NyxPluginAccess access, String key) async {
    _check(access);
    VariableValues.checkKey(key);
    return promptInjectionLedger.readLegacy(access, key);
  }

  Future<void> _hostSetPrompt(
    NyxPluginAccess access,
    String key,
    String? text,
  ) async {
    _require(access, 'prompt.write');
    VariableValues.checkKey(key);
    if (promptInjectionLedger.setLegacy(access, key, text)) {
      _observePromptLease(access);
      model.invalidateNativePluginInputs();
    }
  }

  Future<NyxPluginNetworkResponse> _hostSendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) async {
    _check(access);
    final response = await _networkTransport.send(
      request,
      cancelled: access.revoked,
    );
    _check(access);
    return response;
  }
}

mixin _ChatNativePluginCardRuntimePortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<Map<String, Object?>> readRegexRules(NyxPluginAccess access) =>
      _h._hostReadRegexRules(access);

  Future<void> replaceRegexRules(
    NyxPluginAccess access,
    List<Map<String, Object?>> rules, {
    required int expectedRevision,
  }) => _h._hostReplaceRegexRules(
    access,
    rules,
    expectedRevision: expectedRevision,
  );

  Future<NyxPluginResourceSnapshot> readResources(NyxPluginAccess access) =>
      _h._hostReadResources(access);

  Future<void> requestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  ) => _h._hostRequestResourceOverrides(access, overrides);

  Future<bool> runExporter(NyxExporter exporter) =>
      _h._hostRunExporter(exporter);

  bool get cardRuntimeHandlesWorldbooks => _h._hostCardRuntimeHandlesWorldbooks;

  bool get cardRuntimeHandlesRegex => _h._hostCardRuntimeHandlesRegex;

  List<String> get debugActivePluginIds => _h._hostDebugActivePluginIds;

  NyxCardTextRewriter? get cardRuntimeTextRewriter =>
      _h._hostCardRuntimeTextRewriter;

  Future<String?> attachCardRuntime(NyxCardRuntimeRequest request) =>
      _h._hostAttachCardRuntime(request);

  Future<List<String>> activePromptContributions() =>
      _h._hostActivePromptContributions();

  void consumeEphemeralPrompts(List<NyxPromptInjection> used) =>
      _h._hostConsumeEphemeralPrompts(used);

  Map<String, Object?> activeVariables() => _h._hostActiveVariables();

  Future<String?> readPrompt(NyxPluginAccess access, String key) =>
      _h._hostReadPrompt(access, key);

  Future<void> setPrompt(NyxPluginAccess access, String key, String? text) =>
      _h._hostSetPrompt(access, key, text);

  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) => _h._hostSendNetwork(access, request);
}
