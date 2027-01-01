part of 'chat_view_model.dart';

extension ChatCardScriptCommits on ChatViewModel {
  /// 保存新的独立会话，保留当前选择和草稿；导入方负责提供已校验的完整快照。
  Future<bool> saveDetachedSession(
    ChatSessionSnapshot snapshot, {
    required bool Function() isCurrent,
  }) async {
    final key =
        '${snapshot.character.id}\u0000${snapshot.customTitle ?? snapshot.id}';
    final repository = _catalog.repository;
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !isCurrent() ||
        repository is! ChatSessionRestore ||
        _catalog.find(snapshot.id) != null ||
        _catalog.sessions.any(
          (session) =>
              session.character.id == snapshot.character.id &&
              session.customTitle == snapshot.customTitle &&
              snapshot.customTitle != null,
        ) ||
        !_detachedSessionWrites.add(key)) {
      return false;
    }
    try {
      final saved = await _trackWrite(
        (repository as ChatSessionRestore).restoreIfAbsent(snapshot),
      );
      if (!saved) return false;
      // 备份冻结会等待已准入写入；仍同步目录，避免磁盘已有但列表缺失。
      if (!_disposed && !_retiredAfterRestore) {
        final admitted = _catalog.accept(snapshot, select: false);
        _personas.apply([admitted]);
        _notify();
      }
      return true;
    } finally {
      _detachedSessionWrites.remove(key);
    }
  }

  /// 串行保存角色文档并发布当前会话的新快照，保留消息、变量和草稿。
  Future<bool> updateSessionCharacterSnapshot(
    Future<CharacterCard> Function(bool Function() isCurrent) saveCharacter, {
    required bool Function() isCurrent,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null || token == null || !canEditMessages || !isCurrent()) {
      return false;
    }
    final revision = session.revision;
    bool ownsRevision() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(session.id), session) &&
        session.revision == revision;
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        isCurrent() &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        ownsRevision();
    _editingMessage = true;
    _committingCardScript = true;
    Future<bool> publish() async {
      final character = await saveCharacter(current);
      if (!current() || character.id != session.character.id) return false;
      final candidate = ChatSession.fromSnapshot(
        session.snapshot().copyWith(character: character),
      )..changed(DateTime.now().toUtc());
      final saved = await _persistence.saveGuarded(
        session,
        candidate.snapshot(),
        expectedRevision: revision,
        isCurrent: current,
      );
      if (!saved) return false;
      if (ownsRevision()) {
        session.character = character.frozen();
        session.revision = candidate.revision;
        session.updatedAt = candidate.updatedAt;
        session.savedRevision = candidate.revision;
        session.saveFailed = false;
        if (identical(currentSession, session)) _previewEpoch++;
      }
      return true;
    }

    try {
      return await _trackWrite(publish());
    } finally {
      _committingCardScript = false;
      _editingMessage = false;
      _notify();
    }
  }

  /// Card scripts never mutate the live session before durable publication.
  /// The renderer lease is checked again at the repository's rename admission
  /// boundary; an OS rename already in flight cannot be cancelled by revocation.
  ///
  /// [scopedVariables] is the complete script-owned table (`preset`, `script:*`
  /// and `extension:*` entries). It is persisted inside the same opaque chat
  /// metadata map as `variables`, under `scriptVariables`, and is only written
  /// when the caller actually owns that table.
  ///
  /// [metadataPatch] is the narrow metadata channel used by card scripts. It
  /// accepts only `scriptButtons`, holding the complete button table
  /// `{scriptId: [{name, visible}]}`; an empty table clears every button.
  /// Other chat metadata is preserved and unknown keys are rejected before
  /// publication, so a card script cannot rewrite host-owned metadata.
  Future<int> commitCardScriptStream(
    ChatMessageStream stream, {
    List<ChatMessageRecord> updates = const [],
    Map<String, Object?> scopedVariables = const {},
    Map<String, Object?> metadataPatch = const {},
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    final patch = _cardScriptMetadataPatch(metadataPatch);
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        !canEditMessages ||
        _memorySummary != null ||
        !isCurrent() ||
        session.revision != expectedRevision) {
      throw StateError('stale');
    }
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    final original = session.messageStream;
    if (stream.messages.length != original.messages.length ||
        stream.openingMessageId != original.openingMessageId) {
      throw StateError('unavailable');
    }
    // Rebuild only affected projection links through the existing owner helper.
    // Never trust script-provided turn state, MVU authorization or grants.
    var next = original;
    for (final record in updates) {
      final previous = original.messageAt(original.indexOfId(record.id));
      if (previous == null || record.role != previous.role) {
        throw StateError('invalid');
      }
      if (record.hidden == previous.hidden &&
          record.swipeId == previous.swipeId &&
          listEquals(record.swipes, previous.swipes)) {
        next = next.copyWith(
          messages: [
            for (final item in next.messages)
              item.id == record.id ? record : item,
          ],
        );
      } else {
        next = replaceChatMessageStreamRecord(next, record);
      }
    }
    next = next.copyWith(
      chatMetadata: {
        ...original.chatMetadata,
        'variables': VariableValues(stream.chatVariables).entries,
        if (scopedVariables.isNotEmpty) 'scriptVariables': scopedVariables,
        ...patch,
      },
    );
    return _publishCardScriptStream(
      session,
      token,
      next,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      clearDeferredPresentation: updates.isNotEmpty,
    );
  }

  static const _cardScriptMetadataKeys = {'scriptButtons'};
  static final _cardScriptButtonId = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$',
  );

  /// 只接受 `scriptButtons` 的白名单补丁，并在发布前做防御性深拷贝。
  /// 键、按钮名、可见性以及数量在这里复核，宿主之外的调用方无法借此写入其他元数据。
  static Map<String, Object?> _cardScriptMetadataPatch(
    Map<String, Object?> patch,
  ) {
    if (patch.isEmpty) return const {};
    if (patch.keys.any((key) => !_cardScriptMetadataKeys.contains(key))) {
      throw StateError('invalid');
    }
    final table = patch['scriptButtons'];
    if (table is! Map || table.length > 32) throw StateError('invalid');
    final buttonsByScript = <String, Object?>{};
    for (final entry in table.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (scriptId is! String ||
          !_cardScriptButtonId.hasMatch(scriptId) ||
          buttons is! List ||
          buttons.length > 64) {
        throw StateError('invalid');
      }
      final copied = <Object?>[];
      for (final button in buttons) {
        if (button is! Map) throw StateError('invalid');
        final name = button['name'];
        final visible = button.containsKey('visible')
            ? button['visible']
            : true;
        if (name is! String ||
            name.isEmpty ||
            name.length > 128 ||
            visible is! bool) {
          throw StateError('invalid');
        }
        copied.add(
          Map<String, Object?>.unmodifiable({'name': name, 'visible': visible}),
        );
      }
      buttonsByScript[scriptId] = List<Object?>.unmodifiable(copied);
    }
    return Map<String, Object?>.unmodifiable({
      'scriptButtons': Map<String, Object?>.unmodifiable(buttonsByScript),
    });
  }

  /// Commit only membership and order from a frozen plan. The live owner
  /// supplies surviving records, projection links and session metadata.
  /// [chatVariables] optionally joins the same guarded publication.
  /// New unlinked records are canonical, but the legacy turn UI omits them.
  Future<int> commitCardScriptStructure(
    ChatMessageStream stream, {
    required String sessionId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
    Map<String, Object?>? chatVariables,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        session.id != sessionId ||
        !canEditMessages ||
        _memorySummary != null ||
        session.revision != expectedRevision ||
        !isCurrent()) {
      throw StateError('stale');
    }
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    bool matchesSource(ChatMessageStream live) {
      final source = live.messageAt(sourceIndex);
      return source?.id == sourceId && source?.swipeId == sourceSwipeId;
    }

    final before = session.messageStream;
    if (!matchesSource(before)) throw StateError('stale');
    var next = const ChatCardStructuralPlan().rebuild(
      before: before,
      messages: stream.messages,
    );
    if (identical(next, before)) return expectedRevision;
    if (chatVariables != null) {
      next = next.copyWith(
        chatMetadata: {
          ...next.chatMetadata,
          'variables': VariableValues(chatVariables).entries,
        },
      );
    }

    final last = next.turnLinks.lastOrNull?.state.id;
    final timing = session.worldbookTiming;
    if (timing != null &&
        (timing.turnId != last ||
            next.messages.length < before.messages.length ||
            before.messages.indexed.any(
              (item) => item.$2.id != next.messages[item.$1].id,
            ) ||
            !listEquals(
              before.turnLinks.map((link) => link.state.id).toList(),
              next.turnLinks.map((link) => link.state.id).toList(),
            ))) {
      // 尾部追加不会挪动已有楼层的计时位置；插入、删除或重排旧楼层则会。
      throw StateError('unavailable');
    }
    var restored = session.restoredTurnId;
    if (restored != null && restored != last) {
      if (next.turnLinks.any((link) => link.state.id == restored)) {
        // A restored draft remains associated with its retryable tail.
        throw StateError('unavailable');
      }
      restored = null; // Its pair was removed. Keep the text in the composer.
    }
    return _publishCardScriptStream(
      session,
      token,
      next,
      restoredTurnId: restored,
      expectedRevision: expectedRevision,
      // Check the old frame through write admission. A successful structural
      // commit may itself move or delete that frame's source record.
      isCurrent: () => isCurrent() && matchesSource(session.messageStream),
      clearDeferredPresentation: true,
    );
  }

  /// 卡片文档只提交当前会话可表达的角色提示字段，不改共享角色卡。
  Future<int> commitCardCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) {
    final session = currentSession;
    if (session == null ||
        !isSettingsCurrent(token) ||
        !canChangeModel ||
        !isCurrent() ||
        session.revision != expectedRevision) {
      throw StateError('stale');
    }
    if (!value.isValid) throw StateError('invalid');
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    return _publishCardScriptStream(
      session,
      token,
      session.messageStream,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      characterOverrides: value,
    );
  }

  /// 兼容设置只提交当前会话采样覆盖，复用保存后发布的租约与修订校验。
  Future<int> commitCardSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) {
    final session = currentSession;
    if (session == null ||
        !isSettingsCurrent(token) ||
        !canChangeModel ||
        !isCurrent() ||
        session.revision != expectedRevision) {
      throw StateError('stale');
    }
    if (!value.valid) throw StateError('invalid');
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    return _publishCardScriptStream(
      session,
      token,
      session.messageStream,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      samplingOverrides: value,
    );
  }

  Future<int> _publishCardScriptStream(
    ChatSession session,
    ChatSessionSettingsToken token,
    ChatMessageStream next, {
    required String? restoredTurnId,
    required int expectedRevision,
    required bool Function() isCurrent,
    ChatWorldbookSettings? worldbookSettings,
    ChatResourceSelection? resources,
    ChatCharacterOverrides? characterOverrides,
    ChatSamplingOverrides? samplingOverrides,
    bool allowAuxiliaryGeneration = false,
    bool allowActiveGeneration = false,
    bool clearDeferredPresentation = false,
    void Function(int committedSessionRevision)? onCommitted,
  }) async {
    final candidate = ChatSession.fromSnapshot(session.snapshot());
    if (characterOverrides != null) {
      candidate.characterOverrides = characterOverrides;
    }
    if (samplingOverrides != null) {
      candidate.samplingOverrides = samplingOverrides;
    }
    if (resources != null) candidate.resources = resources;
    if (worldbookSettings != null) {
      candidate.worldbookSettings = worldbookSettings;
    }
    candidate.replaceMessageStream(next);
    candidate.restoredTurnId = restoredTurnId;
    candidate.changed(DateTime.now().toUtc());
    final snapshot = candidate.snapshot();
    bool ownsRevision() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(token.sessionId), session) &&
        session.revision == expectedRevision;
    bool current() =>
        !_disposeStarted &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        (allowActiveGeneration ||
            (allowAuxiliaryGeneration ? _attempt == null : !busy)) &&
        _memorySummary == null &&
        ownsRevision() &&
        isCurrent();
    _editingMessage = true;
    _committingCardScript = true;
    try {
      final saved = await _trackWrite(
        _persistence.saveGuarded(
          session,
          snapshot,
          expectedRevision: expectedRevision,
          isCurrent: current,
        ),
      );
      final active = _canAcknowledgeWrite(current);
      // 重命名发出后可能正好切换会话或卸载卡片。磁盘已提交时同步原会话，
      // 但不向失效的卡片回传成功，也不替换新会话或恢复后的对象。
      if (saved && ownsRevision()) {
        session.replaceMessageStream(next);
        session.restoredTurnId = restoredTurnId;
        if (resources != null) session.resources = resources;
        if (characterOverrides != null) {
          session.characterOverrides = characterOverrides;
        }
        if (samplingOverrides != null) {
          session.samplingOverrides = samplingOverrides;
        }
        if (worldbookSettings != null) {
          session.worldbookSettings = worldbookSettings;
        }
        session.revision = snapshot.revision;
        session.updatedAt = snapshot.updatedAt;
        session.savedRevision = snapshot.revision;
        session.saveFailed = false;
        if (clearDeferredPresentation) _clearDeferredPresentation(session.id);
        if (identical(currentSession, session)) _previewEpoch++;
      }
      // 已完成持久化时先传递真实修订，再让上层复核租约；取消只能拒绝确认，
      // 不能丢失已提交事实，也不能让本次成功写入被旧修订守卫误判为 stale。
      if (saved) onCommitted?.call(snapshot.revision);
      if (!active) throw StateError('stale');
      if (!saved) throw StateError('save_failed');
      return snapshot.revision;
    } finally {
      _committingCardScript = false;
      _editingMessage = false;
      _notify();
    }
  }

  Future<void> _saveNativeStream(
    String sessionId,
    ChatMessageStream stream, {
    bool clearRestoredTurn = false,
    bool Function()? isCurrent,
  }) async {
    final token = captureSettings();
    if (token == null ||
        token.sessionId != sessionId ||
        !canManageSession(sessionId) ||
        _catalog.repository is! ChatSessionGuardedWrite ||
        isCurrent?.call() == false) {
      throw StateError('当前会话暂时无法编辑消息');
    }
    final session = currentSession!;
    final expectedRevision = session.revision;
    final restoredTurnId = clearRestoredTurn ? null : session.restoredTurnId;
    final candidate = ChatSession.fromSnapshot(session.snapshot())
      ..replaceMessageStream(stream)
      ..restoredTurnId = restoredTurnId
      ..changed(DateTime.now().toUtc());
    final saved = await _publishSessionCandidate(
      session,
      candidate.snapshot(),
      expectedRevision: expectedRevision,
      isCurrent: () => isSettingsCurrent(token) && isCurrent?.call() != false,
      publishChanges: () {
        session.replaceMessageStream(stream);
        session.restoredTurnId = restoredTurnId;
      },
    );
    if (!saved) throw StateError('无法保存会话消息');
  }

  Future<bool> _publishSessionCandidate(
    ChatSession session,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
    required void Function() publishChanges,
  }) {
    bool ownsSession() =>
        !_retiredAfterRestore && identical(_catalog.find(session.id), session);
    bool current() =>
        !_disposeStarted &&
        ownsSession() &&
        identical(currentSession, session) &&
        session.revision == expectedRevision &&
        isCurrent();

    _nativeMessageWriteSession = session;
    _editingMessage = true;
    Future<bool> publish() async {
      try {
        final saved = await _persistence.saveGuarded(
          session,
          snapshot,
          expectedRevision: expectedRevision,
          isCurrent: current,
        );
        final active = _canAcknowledgeWrite(current);
        // 已受理的系统重命名不能撤销。只同步原目录中的旧会话对象，
        // 不能把写入结果发布到新会话，也不能给失效租约返回成功。
        if (saved && ownsSession() && session.revision == expectedRevision) {
          publishChanges();
          session.revision = snapshot.revision;
          session.updatedAt = snapshot.updatedAt;
          session.savedRevision = snapshot.revision;
          session.saveFailed = false;
          _previewEpoch++;
        }
        return saved && active;
      } finally {
        final pendingDraft = _pendingNativeMessageDraft;
        _nativeMessageWriteSession = null;
        _pendingNativeMessageDraft = null;
        _editingMessage = false;
        if (pendingDraft != null && ownsSession()) {
          session.draft = pendingDraft;
          session.draftRevision++;
          session.restoredTurnId = null;
          _changed(session, immediate: _disposed);
        }
        _notify();
      }
    }

    return _trackWrite(publish(), reportFailure: false);
  }
}
