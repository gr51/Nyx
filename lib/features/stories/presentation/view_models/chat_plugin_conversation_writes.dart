// 将通用插件会话批次交给真实会话与共享变量所有者，在持久化发布点复核租约和修订。
part of 'chat_view_model.dart';

extension ChatPluginConversationWrites on ChatViewModel {
  /// 双次采集由宿主完成；此处每次只读各自的原文档及其独立修订。
  Future<Map<String, NyxPluginConversationScopeSnapshot>>
  capturePluginConversationScopes({
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final session = currentSession;
    final token = captureSettings();
    if (session == null || token == null) throw StateError('stale');
    final revision = session.revision;
    final character = session.promptCharacter;
    void check() {
      checkCurrent();
      if (!identical(currentSession, session) ||
          !isSettingsCurrent(token) ||
          session.revision != revision ||
          session.promptCharacter.id != character.id) {
        throw StateError('stale');
      }
    }

    final result = <String, NyxPluginConversationScopeSnapshot>{};
    final global = _variables.reader.global;
    if (global != null) {
      final snapshot = await global.load();
      check();
      result['global'] = NyxPluginConversationScopeSnapshot(
        revision: snapshot.revision,
        values: snapshot.values[VariableAddress.global()]?.entries ?? const {},
      );
    }
    if (character.isLibraryManaged) {
      final repository = _variables.reader.characters;
      if (repository != null) {
        final owner = await repository.openVariableOwner(character.id);
        check();
        final snapshot = await owner.load();
        check();
        result['character'] = NyxPluginConversationScopeSnapshot(
          revision: snapshot.revision,
          values:
              snapshot
                  .values[VariableAddress.character(character.id)]
                  ?.entries ??
              const {},
        );
      }
    } else if (character.id == session.character.id) {
      result['character'] = NyxPluginConversationScopeSnapshot(
        revision: revision,
        values: session.messageStream.characterVariables,
      );
    }
    check();
    return Map.unmodifiable(result);
  }

  /// 生成期间仅允许非结构性的变量/元数据写入，且不得覆盖正在流式输出的助手消息。
  bool _canCommitPluginConversationDuringGeneration(
    ChatSession session,
    Map<String, Object?> change,
  ) {
    if (_attempt == null || !canCommitCardResources) return false;
    final activeAssistantId = _attempt?.turnId == null
        ? null
        : session.messageStream.turnLinks
              .where((link) => link.state.id == _attempt!.turnId)
              .firstOrNull
              ?.assistantMessageId;
    final type = change['type'];
    if (type == 'variables.replace') {
      if (change['scope'] == 'message' &&
          activeAssistantId != null &&
          change['messageId'] == activeAssistantId) {
        return false;
      }
      return true;
    }
    if (type == 'messages.patch') {
      final patches = change['patches'];
      if (patches is! List || patches.isEmpty) return false;
      for (final raw in patches) {
        if (raw is! Map) return false;
        if (activeAssistantId != null && raw['id'] == activeAssistantId) {
          return false;
        }
        for (final key in raw.keys) {
          if (key != 'id' && key != 'variables' && key != 'swipeInfo') {
            return false;
          }
        }
      }
      return true;
    }
    return false;
  }

  /// 批量消息只生成一份会话候选，不修改 live 对象，不逐条触发消息 SDK。
  Future<int> commitPluginConversation({
    required int expectedRevision,
    required Map<String, Object?> change,
    required String receiptKey,
    required String requestDigest,
    required void Function() checkCurrent,
    required void Function({int? sessionRevision}) onCommitted,
  }) async {
    checkCurrent();
    final session = currentSession;
    final token = captureSettings();
    final allowDuringGeneration =
        session != null &&
        _canCommitPluginConversationDuringGeneration(session, change);
    if (session == null ||
        token == null ||
        (!canEditMessages && !allowDuringGeneration) ||
        _memorySummary != null) {
      throw StateError('stale');
    }
    if (session.revision != expectedRevision) {
      throw StateError('conflict');
    }
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    final before = session.messageStream;
    if (change['type'] == 'variables.replace' &&
        change['scope'] == 'character' &&
        (session.promptCharacter.isLibraryManaged ||
            session.promptCharacter.id != session.character.id)) {
      throw StateError('unavailable');
    }
    final scopeRevision = change['expectedScopeRevision'];
    if (scopeRevision != null && scopeRevision != expectedRevision) {
      throw StateError('conflict');
    }
    final replay = _pluginConversationReceipt(before, receiptKey);
    if (replay != null) {
      if (replay['digest'] != requestDigest) throw StateError('invalid');
      onCommitted(sessionRevision: session.revision);
      return session.revision;
    }
    final plan = PluginConversationMutation.plan(
      before: before,
      change: change,
      newMessageId: () => 'msg-${newOpaqueId()}',
      createdAt: DateTime.now().toUtc(),
    );
    final next = plan.stream;
    var restored = session.restoredTurnId;
    if (plan.structural) {
      final last = next.turnLinks.lastOrNull?.state.id;
      if (session.worldbookTiming != null &&
          (session.worldbookTiming!.turnId != last ||
              next.messages.length < before.messages.length ||
              before.messages.indexed.any(
                (item) => item.$2.id != next.messages[item.$1].id,
              ) ||
              !listEquals(
                before.turnLinks.map((link) => link.state.id).toList(),
                next.turnLinks.map((link) => link.state.id).toList(),
              ))) {
        throw StateError('unavailable');
      }
      if (restored != null && restored != last) {
        if (next.turnLinks.any((link) => link.state.id == restored)) {
          throw StateError('unavailable');
        }
        restored = null;
      }
    }
    final ledger = _pluginConversationLedger(before);
    ledger[receiptKey] = <String, Object?>{
      'digest': requestDigest,
      'expectedRevision': expectedRevision,
      'revision': expectedRevision + 1,
    };
    while (ledger.length > 256) {
      ledger.remove(ledger.keys.first);
    }
    final persisted = next.copyWith(
      chatMetadata: {
        ...next.chatMetadata,
        'pluginConversationReceipts': ledger,
      },
    );
    final candidate = ChatSession.fromSnapshot(session.snapshot());
    candidate.replaceMessageStream(persisted);
    candidate.restoredTurnId = restored;
    if (plan.worldbookSettings case final settings?) {
      candidate.worldbookSettings = settings;
    }
    candidate.changed(DateTime.now().toUtc());
    final snapshot = candidate.snapshot();
    bool owns() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(session.id), session) &&
        session.revision == expectedRevision;
    bool current() {
      checkCurrent();
      return !_disposeStarted &&
          isSettingsCurrent(token) &&
          identical(currentSession, session) &&
          (allowDuringGeneration || !busy) &&
          _memorySummary == null &&
          owns();
    }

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
      // 真正发布后，即使请求此刻取消，也必须同步原会话与回执，不能留下磁盘/内存分叉。
      if (saved && owns()) {
        session.replaceMessageStream(persisted);
        session.restoredTurnId = restored;
        session.worldbookSettings = candidate.worldbookSettings;
        session.revision = snapshot.revision;
        session.updatedAt = snapshot.updatedAt;
        session.savedRevision = snapshot.revision;
        session.saveFailed = false;
        _recordDeferredPluginPresentation(session.id, before, plan);
        if (identical(currentSession, session)) _previewEpoch++;
      }
      if (saved) onCommitted(sessionRevision: snapshot.revision);
      checkCurrent();
      if (!saved) throw StateError('save_failed');
      if (!identical(currentSession, session) ||
          !isSettingsCurrent(token) ||
          !identical(_catalog.find(session.id), session)) {
        throw StateError('stale');
      }
      return snapshot.revision;
    } finally {
      _committingCardScript = false;
      _editingMessage = false;
      _notify();
    }
  }

  /// 在原 global/character 文档中 CAS 写入，不先改会话副本，不依赖全局镜像修订。
  Future<int> commitPluginConversationSharedScope({
    required String scope,
    required int expectedSessionRevision,
    required int expectedScopeRevision,
    required String operationIdentity,
    required Map<String, Object?> values,
    required void Function() checkCurrent,
    required void Function() onCommitted,
  }) async {
    checkCurrent();
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        !canEditMessages ||
        session.revision != expectedSessionRevision ||
        _memorySummary != null) {
      throw StateError('stale');
    }
    final characterId = session.promptCharacter.id;
    bool valid() {
      checkCurrent();
      return !_disposeStarted &&
          isSettingsCurrent(token) &&
          identical(currentSession, session) &&
          session.revision == expectedSessionRevision &&
          session.promptCharacter.id == characterId &&
          !busy &&
          _memorySummary == null;
    }

    // 原 owner 在实际 publish 处读取 isActive，因而会调用本次请求的同步 guard。
    final lease = VariableWriteLease(isCurrent: valid);
    final safe = VariableValues(values);
    int? revision;
    _editingMessage = true;
    _committingCardScript = true;
    try {
      if (!valid()) throw StateError('stale');
      if (scope == 'global') {
        final owner = _variables.reader.global;
        if (owner == null) throw StateError('unavailable');
        final operation = VariableWriteOperation(
          opId: 'vm2-$expectedScopeRevision-$operationIdentity',
          address: VariableAddress.global(),
          values: safe,
        );
        revision = await _trackWrite(
          owner.writeLeased(
            expectedRevision: expectedScopeRevision,
            operation: operation,
            lease: lease,
          ),
        );
      } else if (scope == 'character') {
        final repository = _variables.reader.characters;
        if (repository == null || !session.promptCharacter.isLibraryManaged) {
          throw StateError('unavailable');
        }
        final owner = await repository.openVariableOwner(characterId);
        if (!valid()) throw StateError('stale');
        final before = await owner.load();
        if (!valid()) throw StateError('stale');
        if (before.revision < expectedScopeRevision) {
          throw StateError('conflict');
        }
        final address = VariableAddress.character(characterId);
        final operation = VariableWriteOperation(
          opId:
              'vo2-$expectedScopeRevision-$expectedScopeRevision-$operationIdentity',
          address: address,
          values: safe,
        );
        // 与原变量 owner 的摘要规则一致；适配层不另建变量存储。
        final digest = sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  address.scope.name,
                  address.ownerId,
                  address.messageId,
                  address.swipeId,
                  PluginConversationMutation.canonical(safe.entries),
                ]),
              ),
            )
            .toString();
        revision = await _trackWrite(
          owner.write(
            expectedRevision: expectedScopeRevision,
            operation: operation,
            digest: digest,
            lease: lease,
          ),
        );
      } else {
        throw StateError('invalid');
      }
      if (revision != null) onCommitted();
      if (!valid()) throw StateError('stale');
      if (revision == null) throw StateError('conflict');
      await refreshActiveVariables();
      if (!valid()) throw StateError('stale');
      _previewEpoch++;
      return revision;
    } finally {
      lease.revoke();
      _committingCardScript = false;
      _editingMessage = false;
      _notify();
    }
  }

  /// 仅读取当前角色目录中的历史会话，输出规范消息而非磁盘或归档内部字段。
  Map<String, Object?> readPluginConversationHistory(String id) {
    final source = currentSession;
    final target = _catalog.find(id);
    if (source == null ||
        target == null ||
        target.character.id != source.character.id ||
        _persistence.isDeleting(id)) {
      throw StateError('not_found');
    }
    return {
      'id': target.id,
      'revision': target.revision,
      'name': target.customTitle ?? target.id,
      'createdAt': target.createdAt.toUtc().toIso8601String(),
      'updatedAt': target.updatedAt.toUtc().toIso8601String(),
      'characterId': target.character.id,
      'messages': [
        for (final record in target.messageStream.messages)
          {
            'id': record.id,
            'role': record.role.value,
            'name': record.name,
            'hidden': record.hidden,
            'text': record.mes,
            'swipes': record.swipes,
            'swipeIndex': record.swipeId,
            'variables': record.variables,
            'swipeInfo': record.swipeInfo,
            'candidateIds': record.candidateIds,
            'createdAt': record.createdAt.toUtc().toIso8601String(),
          },
      ],
      'variables': {'chat': target.messageStream.chatVariables},
    };
  }

  Map<String, Object?>? readPluginConversationReceipt(String receiptKey) {
    final session = currentSession;
    return session == null
        ? null
        : _pluginConversationReceipt(session.messageStream, receiptKey);
  }
}

Map<String, Object?> _pluginConversationLedger(ChatMessageStream stream) {
  final raw = stream.chatMetadata['pluginConversationReceipts'];
  if (raw == null) return {};
  if (raw is! Map<String, Object?> || raw.length > 256) {
    throw StateError('invalid');
  }
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    final value = entry.value;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.key) ||
        value is! Map<String, Object?> ||
        value['digest'] is! String ||
        value['expectedRevision'] is! int ||
        value['revision'] is! int) {
      throw StateError('invalid');
    }
    result[entry.key] = value;
  }
  return result;
}

Map<String, Object?>? _pluginConversationReceipt(
  ChatMessageStream stream,
  String key,
) {
  final value = _pluginConversationLedger(stream)[key];
  return value == null ? null : PluginConversationMutation.object(value);
}
