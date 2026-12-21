// 会话、角色、全局与消息级变量的读写、事务捕获与串行持久化。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginVariables on ChatNativePluginHost {
  Future<Object?> _hostReadVariable(NyxPluginAccess access, String key) async {
    _require(access, 'variables.read');
    VariableValues.checkKey(key);
    // 单键与 readScope(chat) 共用存储值，不能将变量投影混入读改写基础。
    return model.currentSession!.messageStream.chatVariables[key];
  }

  Future<void> _hostWriteVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) async {
    _require(access, 'variables.write');
    VariableValues.checkKey(key);
    final safe = VariableValues({key: value}).entries;
    final session = model.currentSession!;
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final result = _sessionVariableWriter.prepareChat(
          session,
          (current) => {...current, key: safe[key]},
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
        );
        await _saveVariableCandidate(access, result);
      },
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
      revoked: access.revoked,
    );
  }

  /// 固定读取时的会话、角色、消息与候选；异步脚本只在队列外计算。
  Future<NyxPluginVariableTransaction> _hostCaptureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    final session = model.currentSession!;
    final revision = session.revision;
    final characterId = session.promptCharacter.id;
    final target =
        scope == NyxVariableScope.message || scope == NyxVariableScope.swipe
        ? _boundPluginMessage(session.messageStream)
        : null;
    final messageId = target?.id;
    final candidateId = target == null
        ? null
        : target.candidateIds[target.swipeId];
    void checkOwner({bool checkRevision = true}) {
      _check(access);
      if (!identical(model.currentSession, session) ||
          (checkRevision && session.revision != revision) ||
          (scope == NyxVariableScope.character &&
              session.promptCharacter.id != characterId)) {
        throw StateError('变量所属会话或角色已变化，请重新读取后重试');
      }
      if (scope == NyxVariableScope.message ||
          scope == NyxVariableScope.swipe) {
        final current = _boundPluginMessage(session.messageStream);
        if (current == null ||
            current.id != messageId ||
            current.candidateIds[current.swipeId] != candidateId) {
          throw StateError('变量所属消息或候选已变化，请重新读取后重试');
        }
      }
    }

    final before = VariableValues(await readScope(access, scope)).entries;
    checkOwner();
    return NyxPluginVariableTransaction(
      values: before,
      commit: (next, checkCurrent) async {
        void check() {
          checkCurrent();
          checkOwner();
        }

        bool current() {
          try {
            checkCurrent();
            // 旧版本在变换前校验，保存仍走 CAS；提交后只校验租约与 owner，
            // 不能把本次成功写入引起的 revision 递增误判为事务失效。
            checkOwner(checkRevision: false);
            return true;
          } on Object {
            return false;
          }
        }

        check();
        await mutateScopeVariables(access, scope, (values) {
          check();
          if (jsonEncode(values) != jsonEncode(before)) {
            throw StateError('变量已变化，请重新读取后重试');
          }
          return next;
        }, isTransactionCurrent: current);
      },
    );
  }

  /// 同步读取并变换基础值；原会话 revision 和租约在保存发布时再次校验。
  Future<void> _hostMutateChatVariables(
    NyxPluginAccess access,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    final session = model.currentSession!;
    bool current() =>
        isCurrent && access.isCurrent && (isTransactionCurrent?.call() ?? true);
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final result = _sessionVariableWriter.prepareChat(
          session,
          mutate,
          isCurrent: current,
        );
        await _saveVariableCandidate(
          access,
          result,
          isTransactionCurrent: isTransactionCurrent,
        );
      },
      isCurrent: current,
      revoked: access.revoked,
    );
  }

  Future<Map<String, Object?>> _hostReadScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _require(access, 'variables.read');
    final session = model.currentSession!;
    final stream = session.messageStream;
    switch (scope) {
      case NyxVariableScope.chat:
        return Map.unmodifiable(stream.chatVariables);
      case NyxVariableScope.character:
        final character = session.promptCharacter;
        if (!character.isLibraryManaged) {
          // 只有会话角色本身有冻结的会话副本；群聊其他成员没有权威表。
          return character.id == session.character.id
              ? Map.unmodifiable(stream.characterVariables)
              : const <String, Object?>{};
        }
        final snapshot = await model.readVariableScope(
          NyxVariableScope.character,
        );
        _check(access);
        return snapshot;
      case NyxVariableScope.global:
        final snapshot = await model.readVariableScope(NyxVariableScope.global);
        _check(access);
        return snapshot;
      case NyxVariableScope.message:
      case NyxVariableScope.swipe:
        final target = _boundPluginMessage(stream);
        if (target == null) throw StateError('当前会话没有可绑定的消息或 swipe');
        return Map.unmodifiable(target.selectedVariables);
    }
  }

  Future<Map<String, Object?>> _hostReadMessageVariables(
    NyxPluginAccess access,
    String messageId, {
    int? swipeIndex,
  }) async {
    _require(access, 'variables.read');
    final target = _messageVariableTarget(
      model.currentSession!.messageStream,
      messageId,
      swipeIndex,
    );
    return Map.unmodifiable(target.record.variables[target.index]);
  }

  Future<void> _hostReplaceMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> values, {
    int? swipeIndex,
  }) async {
    _require(access, 'variables.write');
    final session = model.currentSession!;
    final safe = VariableValues(values).entries;
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final target = _messageVariableTarget(
          session.messageStream,
          messageId,
          swipeIndex,
        );
        final result = _sessionVariableWriter.prepareMessage(
          session,
          messageId,
          target.candidateId,
          (_) => safe,
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
        );
        await _saveVariableCandidate(access, result);
      },
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
      revoked: access.revoked,
    );
  }

  Future<void> _hostMutateMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    int? swipeIndex,
  }) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    final session = model.currentSession!;
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final target = _messageVariableTarget(
          session.messageStream,
          messageId,
          swipeIndex,
        );
        final result = _sessionVariableWriter.prepareMessage(
          session,
          messageId,
          target.candidateId,
          mutate,
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
        );
        await _saveVariableCandidate(access, result);
      },
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
      revoked: access.revoked,
    );
  }

  Future<void> _hostReplaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) async {
    _require(access, 'variables.write');
    final session = model.currentSession!;
    final safe = VariableValues(values).entries;
    switch (scope) {
      case NyxVariableScope.global:
      case NyxVariableScope.character:
        final character = session.promptCharacter;
        if (scope == NyxVariableScope.character &&
            !character.isLibraryManaged) {
          if (character.id != session.character.id) {
            throw StateError('当前发言角色没有变量持久化仓库');
          }
          await _sessionVariableWriter.serialize(
            session,
            () async {
              _requireSessionVariableWrite(access);
              final result = _sessionVariableWriter.prepareCharacter(
                session,
                (_) => safe,
                isCurrent: () {
                  _check(access);
                  return isCurrent;
                },
              );
              await _saveVariableCandidate(access, result);
            },
            isCurrent: () {
              _check(access);
              return isCurrent;
            },
            revoked: access.revoked,
          );
          return;
        }
        await _sessionVariableWriter.serializeScope<void>(
          _scopeQueueKey(session, scope),
          () => model.replaceSharedPluginVariableScope(
            sessionId,
            scope,
            safe,
            isCurrent: () {
              _check(access);
              return isCurrent;
            },
            revoked: access.revoked,
          ),
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
          revoked: access.revoked,
        );
        return;
      case NyxVariableScope.chat:
        await _sessionVariableWriter.serialize(
          session,
          () async {
            _requireSessionVariableWrite(access);
            final result = _sessionVariableWriter.prepareChat(
              session,
              (_) => safe,
              isCurrent: () {
                _check(access);
                return isCurrent;
              },
            );
            await _saveVariableCandidate(access, result);
          },
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
          revoked: access.revoked,
        );
        return;
      case NyxVariableScope.message:
      case NyxVariableScope.swipe:
        final target = _boundPluginMessage(session.messageStream);
        if (target == null) {
          throw StateError('当前会话没有可绑定的消息或 swipe');
        }
        final candidateId = target.candidateIds[target.swipeId];
        await _sessionVariableWriter.serialize(
          session,
          () async {
            _requireSessionVariableWrite(access);
            final result = _sessionVariableWriter.prepareMessage(
              session,
              target.id,
              candidateId,
              (_) => safe,
              isCurrent: () {
                _check(access);
                return isCurrent;
              },
            );
            await _saveVariableCandidate(access, result);
          },
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
          revoked: access.revoked,
        );
        return;
    }
  }

  /// 共享作用域经仓库 CAS；会话作用域在同一队列内读取、变换并保存。
  Future<void> _hostMutateScopeVariables(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    bool current() =>
        isCurrent && access.isCurrent && (isTransactionCurrent?.call() ?? true);
    if (!current()) throw StateError('变量事务已失效');
    if (scope == NyxVariableScope.chat) {
      await mutateChatVariables(
        access,
        mutate,
        isTransactionCurrent: isTransactionCurrent,
      );
      return;
    }
    final session = model.currentSession!;
    final character = session.promptCharacter;
    if (scope == NyxVariableScope.global ||
        (scope == NyxVariableScope.character && character.isLibraryManaged)) {
      await _sessionVariableWriter.serializeScope<void>(
        _scopeQueueKey(session, scope),
        () => model.mutateSharedPluginVariableScope(
          sessionId,
          scope,
          (values) => _sessionVariableWriter.transformShared(
            session,
            values,
            mutate,
            isCurrent: current,
          ),
          isCurrent: current,
          revoked: access.revoked,
        ),
        isCurrent: current,
        revoked: access.revoked,
      );
      return;
    }
    final target =
        scope == NyxVariableScope.message || scope == NyxVariableScope.swipe
        ? _boundPluginMessage(session.messageStream)
        : null;
    final candidateId = target == null
        ? null
        : target.candidateIds[target.swipeId];
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final SessionVariableWriteResult result;
        switch (scope) {
          case NyxVariableScope.character:
            if (character.id != session.character.id) {
              throw StateError('当前发言角色没有变量持久化仓库');
            }
            result = _sessionVariableWriter.prepareCharacter(
              session,
              mutate,
              isCurrent: current,
            );
          case NyxVariableScope.message:
          case NyxVariableScope.swipe:
            if (target == null || candidateId == null) {
              throw StateError('当前会话没有可绑定的消息或 swipe');
            }
            result = _sessionVariableWriter.prepareMessage(
              session,
              target.id,
              candidateId,
              mutate,
              isCurrent: current,
            );
          case NyxVariableScope.chat:
          case NyxVariableScope.global:
            throw StateError('该作用域由独立写入端口处理');
        }
        await _saveVariableCandidate(
          access,
          result,
          isTransactionCurrent: isTransactionCurrent,
        );
      },
      isCurrent: current,
      revoked: access.revoked,
    );
  }

  String _scopeQueueKey(ChatSession session, NyxVariableScope scope) =>
      '${scope.name}:${scope == NyxVariableScope.character ? session.promptCharacter.id : session.id}';

  void _requireSessionVariableWrite(NyxPluginAccess access) {
    _require(access, 'variables.write');
    if (!model.canManageSession(sessionId) || !model.canEditMessages) {
      throw StateError('当前会话暂时无法修改变量');
    }
  }

  Future<void> _saveVariableCandidate(
    NyxPluginAccess access,
    SessionVariableWriteResult result, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.write');
    if (!await model.saveSessionVariables(
      result.session,
      stream: result.stream,
      expectedRevision: result.expectedRevision,
      isCurrent: () =>
          isCurrent &&
          access.isCurrent &&
          (isTransactionCurrent?.call() ?? true),
    )) {
      throw StateError('无法保存会话变量，请重试保存');
    }
    _check(access);
    model.invalidateNativePluginInputs();
  }

  _MessageVariableTarget _messageVariableTarget(
    ChatMessageStream stream,
    String messageId,
    int? swipeIndex,
  ) {
    final index = stream.indexOfId(messageId);
    final record = index < 0 ? null : stream.messageAt(index);
    if (record == null) throw StateError('消息 ID 不属于当前会话');
    final selected = swipeIndex ?? record.swipeId;
    if (selected < 0 || selected >= record.swipes.length) {
      throw RangeError('swipeIndex');
    }
    final candidateId = record.candidateIdAt(selected);
    if (candidateId == null) throw StateError('消息候选已失效');
    return _MessageVariableTarget(record, selected, candidateId);
  }

  ChatMessageRecord? _boundPluginMessage(ChatMessageStream stream) => stream
      .messages
      .reversed
      .where((message) => message.role != ChatMessageRole.system)
      .firstOrNull;
}

mixin _ChatNativePluginVariablePortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<Object?> readVariable(NyxPluginAccess access, String key) =>
      _h._hostReadVariable(access, key);

  Future<void> writeVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) => _h._hostWriteVariable(access, key, value);

  Future<NyxPluginVariableTransaction> captureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) => _h._hostCaptureVariableTransaction(access, scope);

  Future<void> mutateChatVariables(
    NyxPluginAccess access,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) => _h._hostMutateChatVariables(
    access,
    mutate,
    isTransactionCurrent: isTransactionCurrent,
  );

  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) => _h._hostReadScope(access, scope);

  Future<Map<String, Object?>> readMessageVariables(
    NyxPluginAccess access,
    String messageId, {
    int? swipeIndex,
  }) => _h._hostReadMessageVariables(access, messageId, swipeIndex: swipeIndex);

  Future<void> replaceMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> values, {
    int? swipeIndex,
  }) => _h._hostReplaceMessageVariables(
    access,
    messageId,
    values,
    swipeIndex: swipeIndex,
  );

  Future<void> mutateMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    int? swipeIndex,
  }) => _h._hostMutateMessageVariables(
    access,
    messageId,
    mutate,
    swipeIndex: swipeIndex,
  );

  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) => _h._hostReplaceScope(access, scope, values);

  Future<void> mutateScopeVariables(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) => _h._hostMutateScopeVariables(
    access,
    scope,
    mutate,
    isTransactionCurrent: isTransactionCurrent,
  );
}
