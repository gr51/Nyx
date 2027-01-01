// 管理会话设置写入（模型、采样、外观、资源与摘要触发）以及保存失败后的重试排空。
part of 'chat_view_model.dart';

final class _ChatSessionSettingsController {
  _ChatSessionSettingsController(this.model);

  final ChatViewModel model;

  Future<bool> setGroup(
    ChatSessionSettingsToken token,
    ChatGroup? value, {
    required ChatGroup? expected,
  }) async {
    if (!model.isSettingsCurrent(token) || !model.canChangeModel) return false;
    final session = model.currentSession!;
    if (session.group != expected) return false;
    model._savingSessionSettings = true;
    try {
      session.group = value;
      session.pendingGroupSpeaker = null;
      model._changed(session);
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      return await saved && model.isSettingsCurrent(token);
    } finally {
      model._savingSessionSettings = false;
      model._notify();
    }
  }

  Future<bool> selectGroupSpeaker(String id) {
    final token = model.captureSettings();
    final group = model.currentSession?.group;
    final member = group?.member(id);
    if (token == null || group == null || member?.canSpeak != true) {
      return Future.value(false);
    }
    return setGroup(token, group.withManualSpeaker(id), expected: group);
  }

  Future<bool> setSessionNote(
    ChatSessionSettingsToken token,
    ChatSessionNote value, {
    ChatSessionNote? expected,
  }) async {
    if (!model.isSettingsCurrent(token) ||
        !model.canChangeModel ||
        !value.valid) {
      return false;
    }
    final session = model.currentSession!;
    if (expected != null && session.sessionNote != expected) return false;
    model._savingSessionSettings = true;
    try {
      if (session.sessionNote != value) {
        session.sessionNote = value;
        model._changed(session);
      }
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      return await saved && model.isSettingsCurrent(token);
    } finally {
      model._savingSessionSettings = false;
      model._notify();
    }
  }

  Future<bool> setStoryScript(
    ChatSessionSettingsToken token,
    ChatStoryScript value, {
    ChatStoryScript? expected,
  }) async {
    if (!model.isSettingsCurrent(token) ||
        !model.canChangeModel ||
        !value.valid) {
      return false;
    }
    final session = model.currentSession!;
    if (expected != null && session.storyScript != expected) return false;
    model._savingSessionSettings = true;
    try {
      if (session.storyScript != value) {
        session.storyScript = value;
        model._changed(session);
      }
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      return await saved && model.isSettingsCurrent(token);
    } finally {
      model._savingSessionSettings = false;
      model._notify();
    }
  }

  Future<bool> setCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required ChatCharacterOverrides expected,
  }) async {
    if (!model.isSettingsCurrent(token) ||
        !model.canChangeModel ||
        !value.isValid) {
      return false;
    }
    final session = model.currentSession!;
    if (session.characterOverrides != expected) return false;
    model._savingSessionSettings = true;
    try {
      if (session.characterOverrides != value) {
        session.characterOverrides = value;
        model._changed(session);
      }
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      return await saved && model.isSettingsCurrent(token);
    } finally {
      model._savingSessionSettings = false;
      model._notify();
    }
  }

  Future<bool> setSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required ChatSamplingOverrides expected,
  }) async {
    if (!model.isSettingsCurrent(token) ||
        !model.canChangeModel ||
        !value.valid) {
      return false;
    }
    final session = model.currentSession!;
    if (session.samplingOverrides != expected) return false;
    model._savingSessionSettings = true;
    try {
      if (session.samplingOverrides != value) {
        session.samplingOverrides = value;
        model._changed(session);
      }
      final saved = model._trackWrite(model._persistence.save(session));
      model._notify();
      return await saved && model.isSettingsCurrent(token);
    } finally {
      model._savingSessionSettings = false;
      model._notify();
    }
  }

  bool setWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value,
  ) {
    if (!model.isSettingsCurrent(token) || !model.canChangeResources) {
      return false;
    }
    final session = model.currentSession!;
    if (session.worldbookSettings == value) return true;
    session.worldbookSettings = value;
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  Future<int> commitCardResourceSelection(
    ChatSessionSettingsToken token,
    ChatResourceSelection value, {
    required int expectedRevision,
    required bool Function() isCurrent,
    void Function(int committedSessionRevision)? onCommitted,
  }) {
    final session = model.currentSession;
    if (session == null ||
        !model.isSettingsCurrent(token) ||
        !model.canCommitCardResources ||
        !isCurrent()) {
      throw StateError('stale');
    }
    if (session.revision != expectedRevision) {
      throw StateError('conflict');
    }
    if (model._catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    return model._publishCardScriptStream(
      session,
      token,
      session.messageStream,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      resources: value,
      allowAuxiliaryGeneration: true,
      allowActiveGeneration: true,
      onCommitted: onCommitted,
    );
  }

  Future<int> commitCardWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) {
    final session = model.currentSession;
    if (session == null ||
        !model.isSettingsCurrent(token) ||
        !model.canChangeResources ||
        !isCurrent() ||
        session.revision != expectedRevision) {
      throw StateError('stale');
    }
    if (model._catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    return model._publishCardScriptStream(
      session,
      token,
      session.messageStream,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      worldbookSettings: value,
    );
  }

  bool selectOpening(ChatSessionSettingsToken token, int index) {
    if (!model.isSettingsCurrent(token) || !model.canChangeOpening) {
      return false;
    }
    final session = model.currentSession!;
    final previous = session.opening;
    final previousIndex = session.openingIndex;
    if (!session.selectOpening(index)) return false;
    if (session.opening == previous && session.openingIndex == previousIndex) {
      return true;
    }
    model._clearDeferredPresentation(session.id);
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  bool setResources(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) {
    if (!model.isSettingsCurrent(token) || !model.canChangeResources) {
      return false;
    }
    final session = model.currentSession!;
    if (session.resources == value) return true;
    session.resources = value;
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  bool setPersona(ChatSessionSettingsToken token, String? personaId) {
    if (!model.isSettingsCurrent(token) || !model.canChangeModel) return false;
    final session = model.currentSession!;
    if (session.personaId == personaId) return true;
    session.personaId = personaId;
    model._personas.apply([session]);
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  bool setModelTarget(ChatSessionSettingsToken token, ModelTarget? target) {
    if (!model.isSettingsCurrent(token) || !model.canChangeModel) return false;
    final session = model.currentSession!;
    if (session.modelTarget == target) {
      if (target != null && session.failure == ChatFailureKind.notConfigured) {
        session.failure = null;
        model._changed(session, immediate: true);
        model._notify();
      }
      return true;
    }
    session.modelTarget = target;
    if (session.failure == ChatFailureKind.notConfigured) {
      session.failure = null;
    }
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  bool get canChangeAppearance =>
      !model._committingCardScript &&
      (model._nativeMessageWriteSession == null ||
          !identical(model.currentSession, model._nativeMessageWriteSession)) &&
      model.captureSettings() != null &&
      !model._writesFrozen &&
      !model._retiredAfterRestore &&
      !model._acceptanceSaves.containsKey(model.sessionId);

  Future<bool> setAppearance(
    ChatSessionSettingsToken token,
    ChatAppearanceOverrides? overrides,
  ) async {
    // Never suspend an entire override snapshot across a send-acceptance save.
    if (!model.isSettingsCurrent(token) || !canChangeAppearance) return false;
    final session = model.currentSession!;
    if (session.appearanceOverrides == overrides) return true;
    session.appearanceOverrides = overrides;
    model._changed(session, immediate: true);
    model._notify();
    return true;
  }

  bool canGenerateMemorySummary(
    ChatSessionSettingsToken token, {
    bool background = false,
  }) =>
      model._memory != null &&
      model.isSettingsCurrent(token) &&
      model.canChangeModel &&
      (background || !model.autoSummary.running);

  /// [background] 的自动摘要只在消息流变化时失效，输入草稿不打断它。
  MemorySummaryOperation? startMemorySummary(
    ChatSessionSettingsToken token, {
    bool background = false,
  }) {
    if (model._memorySummary != null ||
        !canGenerateMemorySummary(token, background: background)) {
      return null;
    }
    final memory = model._memory!;
    final session = model.currentSession!;
    final revision = session.revision;
    final stream = session.messageStream;
    final attempt = ChatMemorySummary(session);
    bool current() =>
        identical(model._memorySummary?.attempt, attempt) &&
        model.isSettingsCurrent(token) &&
        identical(model.currentSession, session) &&
        (background
            ? identical(session.messageStream, stream)
            : session.revision == revision) &&
        !model.busy;
    model._memorySummary = (attempt: attempt, isCurrent: current);
    final result = attempt.generate(
      memory: memory,
      connections: model._connections,
      generation: model._runner.repository,
      resources: model.resources,
      defaultReplyTokens: model._defaultMaxTokens,
      maxRequestBytes: model._maxRequestBytes,
      isCurrent: current,
      tokenizerProvider: model._tokenizerProvider,
    );
    // 生成失败只交给记忆页；备份等待它退出，不能把失败当作会话写入错误。
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => model._generationTasks.remove(tracked));
    model._generationTasks.add(tracked);
    return MemorySummaryOperation(
      result: result,
      cancel: () {
        if (identical(model._memorySummary?.attempt, attempt)) {
          _cancelMemorySummary();
        }
      },
      saveEntries: (entries) async {
        if (!current()) return false;
        await model._trackWrite(memory.saveEntries(token.sessionId, entries));
        return true;
      },
    );
  }

  bool _cancelMemorySummary() {
    final summary = model._memorySummary;
    if (summary == null) return false;
    model._memorySummary = null;
    summary.attempt.cancel();
    return true;
  }

  Future<bool> retrySave([String? id]) async {
    final session = id == null ? model.currentSession : model._catalog.find(id);
    if (model._disposed ||
        model._writesFrozen ||
        model._retiredAfterRestore ||
        !model._catalog.ready ||
        session == null) {
      return false;
    }
    final save = model._saveStable(session);
    model._notify();
    final saved = await save;
    if (saved &&
        identical(model.currentSession, session) &&
        identical(model._operationSession(session.id), session) &&
        model._sessionOperations != null) {
      model._startOperationRecovery(session);
    }
    return saved;
  }

  /// Returns false while frozen/retired or when a pending write failed.
  /// 只有持有冻结租约的操作可写入最后一个检查点。
  Future<bool> flush() => _flush();

  Future<bool> _flush({bool forBackup = false}) async {
    bool blocked() =>
        model._retiredAfterRestore || (model._backupWritesFrozen && !forBackup);
    if (blocked()) {
      return false;
    }
    var pendingFailed = false;
    try {
      await model.ready;
    } catch (_) {
      pendingFailed = true;
    }
    try {
      while (model._catalogLoads.isNotEmpty) {
        final pending = List<Future<void>>.of(model._catalogLoads);
        await Future.wait(pending);
        model._catalogLoads.removeAll(pending);
      }
    } catch (_) {
      pendingFailed = true;
    }
    try {
      while (model._inFlightWrites.isNotEmpty ||
          model._acceptanceSaves.isNotEmpty ||
          model._pluginGrantSaves.isNotEmpty) {
        final pendingWrites = List<Future<void>>.of(model._inFlightWrites);
        await Future.wait([
          ...pendingWrites,
          for (final save in model._acceptanceSaves.values)
            save.then<void>((_) {}),
          for (final save in model._pluginGrantSaves.values)
            save.then<void>((_) {}),
        ]);
        model._inFlightWrites.removeAll(pendingWrites);
      }
      // Timer checkpoints are owned by persistence rather than model._trackWrite.
      // Even a different session's failure must not skip these pending writes.
      await model._persistence.drainAccepted();
      if (pendingFailed ||
          blocked() ||
          (model._backupWritesFrozen &&
              (model._drainWriteFailed ||
                  model.sessions.any((session) => session.saveFailed)))) {
        return false;
      }
      final flushed = await model._persistence.flush(
        model.sessions,
        allowPaused: forBackup,
      );
      return flushed;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setPluginGrants(
    ChatSessionSettingsToken token,
    Iterable<ChatPluginGrant> values, {
    bool nativeCardRuleAuthorization = false,
  }) async {
    final next = ChatPluginGrant.validated(values);
    final liveSession = model.currentSession;
    final cardRuleGrants = next.where((grant) => grant.id == 'nyx-card-rules');
    final otherGrantsUnchanged =
        liveSession != null &&
        listEquals(
          liveSession.pluginGrants
              .where((grant) => grant.id != 'nyx-card-rules')
              .toList(),
          next.where((grant) => grant.id != 'nyx-card-rules').toList(),
        );
    final cardRuleApproval =
        nativeCardRuleAuthorization &&
        model._attempt != null &&
        identical(model._attempt!.session, liveSession) &&
        liveSession != null &&
        otherGrantsUnchanged &&
        cardRuleGrants.length == 1 &&
        cardRuleGrants.single.capabilities.length == 1 &&
        cardRuleGrants.single.capabilities.contains('card.rules') &&
        (!liveSession.pluginGrants.any(
              (grant) => grant.id == 'nyx-card-rules',
            ) ||
            liveSession.pluginGrants
                    .where((grant) => grant.id == 'nyx-card-rules')
                    .single ==
                cardRuleGrants.single);
    if (!model.isSettingsCurrent(token) ||
        (!model.canChangeResources && !cardRuleApproval)) {
      return false;
    }
    final session = model.currentSession!;
    model._pluginGrants.remember(session);
    final previous = session.pluginGrants;
    if (listEquals(previous, next)) return !session.saveFailed;
    final completion = Completer<bool>();
    model._pluginGrantSaves[session.id] = completion.future;
    session.pluginGrants = next;
    model._changed(session);
    var saved = false;
    try {
      saved = await model._trackWrite(model._persistence.save(session));
      if (saved) {
        model._pluginGrants.didSave(session, next);
      } else {
        session.pluginGrants = previous;
        session.changed(DateTime.now().toUtc());
      }
    } finally {
      model._pluginGrantSaves.remove(session.id);
      completion.complete(saved);
      if (saved && session.dirty && !model._disposed) {
        model._persistence.checkpoint(session);
      }
      model._notify();
    }
    return saved && model.isSettingsCurrent(token);
  }
}

mixin _ChatSessionSettingsFacadeMixin on _ChatViewModelBase {
  Future<bool> setGroup(
    ChatSessionSettingsToken token,
    ChatGroup? value, {
    required ChatGroup? expected,
  }) => _settings.setGroup(token, value, expected: expected);

  Future<bool> selectGroupSpeaker(String id) =>
      _settings.selectGroupSpeaker(id);

  Future<bool> setSessionNote(
    ChatSessionSettingsToken token,
    ChatSessionNote value, {
    ChatSessionNote? expected,
  }) => _settings.setSessionNote(token, value, expected: expected);

  Future<bool> setStoryScript(
    ChatSessionSettingsToken token,
    ChatStoryScript value, {
    ChatStoryScript? expected,
  }) => _settings.setStoryScript(token, value, expected: expected);

  Future<bool> setCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required ChatCharacterOverrides expected,
  }) => _settings.setCharacterOverrides(token, value, expected: expected);

  Future<bool> setSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required ChatSamplingOverrides expected,
  }) => _settings.setSamplingOverrides(token, value, expected: expected);

  bool setWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value,
  ) => _settings.setWorldbookSettings(token, value);

  /// 脚本只修改当前会话资源选择，受相同的持久化、租约与 CAS 保护。
  Future<int> commitCardResourceSelection(
    ChatSessionSettingsToken token,
    ChatResourceSelection value, {
    required int expectedRevision,
    required bool Function() isCurrent,
    void Function(int committedSessionRevision)? onCommitted,
  }) => _settings.commitCardResourceSelection(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
    onCommitted: onCommitted,
  );

  /// 脚本扫描设置采用租约与会话 CAS，保存完成后再发布。
  Future<int> commitCardWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _settings.commitCardWorldbookSettings(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );

  bool selectOpening(ChatSessionSettingsToken token, int index) =>
      _settings.selectOpening(token, index);

  bool setResources(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) => _settings.setResources(token, value);

  bool setPersona(ChatSessionSettingsToken token, String? personaId) =>
      _settings.setPersona(token, personaId);

  bool setModelTarget(ChatSessionSettingsToken token, ModelTarget? target) =>
      _settings.setModelTarget(token, target);

  bool get canChangeAppearance => _settings.canChangeAppearance;

  Future<bool> setAppearance(
    ChatSessionSettingsToken token,
    ChatAppearanceOverrides? overrides,
  ) => _settings.setAppearance(token, overrides);

  bool canGenerateMemorySummary(ChatSessionSettingsToken token) =>
      _settings.canGenerateMemorySummary(token);

  MemorySummaryOperation? startMemorySummary(
    ChatSessionSettingsToken token, {
    bool background = false,
  }) => _settings.startMemorySummary(token, background: background);

  Future<bool> setPluginGrants(
    ChatSessionSettingsToken token,
    Iterable<ChatPluginGrant> values, {
    bool nativeCardRuleAuthorization = false,
  }) => _settings.setPluginGrants(
    token,
    values,
    nativeCardRuleAuthorization: nativeCardRuleAuthorization,
  );

  Future<bool> retrySave([String? id]) => _settings.retrySave(id);

  Future<bool> flush() => _settings.flush();
}
