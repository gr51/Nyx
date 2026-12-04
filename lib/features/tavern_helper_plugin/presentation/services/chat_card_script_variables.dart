// 承载卡片脚本变量作用域与本地存储镜像：作用域读写沿用会话 CAS，localStorage 在宿主间同步。
part of 'chat_card_script_host.dart';

/// 变量与持久化镜像的私有实现，复用宿主的租约、回执和会话序列化。
extension ChatCardScriptVariables on ChatCardScriptHost {
  ChatCardMessageVariableWriter? get writeMessageVariables =>
      _injectedWriteMessageVariables ?? _writeMessageVariables;

  Future<int?> _writeMessageVariables(
    String sessionId,
    String messageId,
    int swipeId, {
    required int expectedRevision,
    required String opId,
    required Map<String, Object?> values,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final session = _session;
    if (session == null || session.id != sessionId) return Future.value(null);
    final stream = session.messageStream;
    final index = stream.indexOfId(messageId);
    final source = index < 0 ? null : stream.messageAt(index);
    if (source == null || swipeId < 0 || swipeId >= source.variables.length) {
      return Future.value(null);
    }
    final candidateId = source.candidateIdAt(swipeId);
    if (candidateId == null) return Future.value(null);
    final safe = VariableValues(values).entries;
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              ChatCardScriptHost._canonical({
                'method': 'vars.message.replace',
                'expectedRevision': expectedRevision,
                'source': [sessionId, messageId, candidateId],
                'variables': safe,
              }),
            ),
          ),
        )
        .toString();
    final key = ('vars-message:$messageId:$candidateId', opId);
    final receipt = _receipts[key];
    if (receipt != null) {
      return Future.value(
        receipt.digest == digest && receipt.revision == expectedRevision + 1
            ? receipt.revision
            : null,
      );
    }
    if (_receipts.length >= 256) return Future.value(null);
    return _serializeWrite<int?>(
      session,
      (current) async {
        if (!current() || session.revision != expectedRevision) return null;
        final latestStream = session.messageStream;
        final latestIndex = latestStream.indexOfId(messageId);
        final latest = latestIndex < 0
            ? null
            : latestStream.messageAt(latestIndex);
        final latestSwipe = latest?.candidateIds.indexOf(candidateId) ?? -1;
        if (latest == null ||
            latestSwipe < 0 ||
            latestSwipe >= latest.variables.length ||
            latest.candidateIdAt(latestSwipe) != candidateId) {
          return null;
        }
        final variables = List<Map<String, Object?>>.of(latest.variables);
        variables[latestSwipe] = safe;
        final updated = ChatMessageRecord(
          id: latest.id,
          role: latest.role,
          name: latest.name,
          hidden: latest.hidden,
          mes: latest.mes,
          createdAt: latest.createdAt,
          swipes: latest.swipes,
          candidateIds: latest.candidateIds,
          swipeId: latest.swipeId,
          variables: variables,
          swipeInfo: latest.swipeInfo,
          extra: latest.extra,
        );
        final next = latestStream.copyWith(
          messages: [
            for (final item in latestStream.messages)
              item.id == latest.id ? updated : item,
          ],
        );
        bool beforeCommitCurrent() =>
            current() &&
            session.revision == expectedRevision &&
            session.messageStream.indexOfId(messageId) == latestIndex &&
            session.messageStream
                    .messageAt(latestIndex)
                    ?.candidateIdAt(latestSwipe) ==
                candidateId;
        _writing = true;
        try {
          final revision = await chat.commitCardScriptStream(
            next,
            updates: [updated],
            expectedRevision: expectedRevision,
            isCurrent: beforeCommitCurrent,
          );
          if (session.revision != revision ||
              session.savedRevision != revision ||
              session.saveFailed) {
            return null;
          }
          _receipts[key] = (digest: digest, revision: revision);
          return revision;
        } on StateError {
          return null;
        } on Object {
          return null;
        } finally {
          _writing = false;
        }
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// Script-owned variable tables persisted with the chat: `preset` and the
  /// per-id `script:<id>` / `extension:<id>` entries. They live beside the
  /// persisted chat table in opaque chat metadata, so they survive reloads and
  /// share the same revision CAS as every other card script write.
  Map<String, Object?> get _scriptVariables {
    final raw = _session?.messageStream.chatMetadata['scriptVariables'];
    if (raw is! Map<String, Object?>) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.value is Map<String, Object?>)
          entry.key: Map<String, Object?>.of(
            entry.value as Map<String, Object?>,
          ),
    };
  }

  Future<int> _writeScriptScope(
    String key,
    Map<String, Object?> values, {
    required String opId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required String candidateId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final session = _session!;
    final safe = VariableValues(values).entries;
    bool sourceCurrent() {
      final latest = session.messageStream.messageAt(sourceIndex);
      return latest != null &&
          latest.id == sourceId &&
          latest.swipeId == sourceSwipeId &&
          latest.candidateIdAt(sourceSwipeId) == candidateId;
    }

    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              ChatCardScriptHost._canonical({
                'method': 'vars.scope.replace',
                'expectedRevision': expectedRevision,
                'scope': key,
                'source': [sourceId, candidateId],
                'variables': safe,
              }),
            ),
          ),
        )
        .toString();
    final receiptKey = ('vars-scope:$key', opId);
    final receipt = _receipts[receiptKey];
    if (receipt != null) {
      if (receipt.digest != digest ||
          receipt.revision != expectedRevision + 1) {
        throw StateError('stale');
      }
      return Future.value(receipt.revision);
    }
    if (_receipts.length >= 256) throw StateError('limit');
    return _serializeWrite<int>(
      session,
      (current) async {
        if (!current() ||
            session.revision != expectedRevision ||
            !sourceCurrent()) {
          throw StateError('stale');
        }
        _writing = true;
        try {
          final revision = await chat.commitCardScriptStream(
            session.messageStream,
            scopedVariables: {..._scriptVariables, key: safe},
            expectedRevision: expectedRevision,
            isCurrent: () =>
                current() &&
                session.revision == expectedRevision &&
                sourceCurrent(),
          );
          if (session.revision != revision ||
              session.savedRevision != revision ||
              session.saveFailed) {
            throw StateError('save_failed');
          }
          _receipts[receiptKey] = (digest: digest, revision: revision);
          return revision;
        } finally {
          _writing = false;
        }
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// 首帧同步 API 使用仓库实际读出的共享表，能力不再取决于异步界面缓存是否已刷新。
  Future<void> prepareVariables() =>
      _variablePreparation ??= _prepareVariables();

  Future<void> _prepareVariables() async {
    final reader = readScopedVariables;
    if (reader == null || !_current()) return;
    await Future.wait([
      for (final scope in ['global', 'character'])
        () async {
          try {
            final values = await reader(scope).timeout(prepareTimeout);
            if (_current()) {
              _sharedVariableSnapshots[scope] = ChatCardScriptHost._safe(
                values,
              );
            }
          } on Object {
            // 读取失败的表保持不可用，不能用空表覆盖仓库中的真实数据。
          }
        }(),
    ]);
  }

  bool _hasActiveVariableScope(String scope) {
    if (_sharedVariableSnapshots.containsKey(scope)) return true;
    final active = chat.readActiveVariableSnapshot(_session?.id ?? '');
    final session = _session;
    if (active == null || session == null) return false;
    return switch (scope) {
      'character' => active.values.containsKey(
        VariableAddress.character(session.promptCharacter.id),
      ),
      _ => false,
    };
  }

  /// Durable chat-variable replacement used by `/setvar`, `/addvar` and the
  /// `/setchavar` aliases. The guarded stream owner keeps revision CAS and
  /// publication; no receipt is minted because the grammar has no operation id.
  Future<int> _commitChatVariables(
    int expectedRevision,
    Map<String, Object?> values,
    bool Function() requestCurrent,
  ) async {
    _check(requestCurrent);
    final session = _session!;
    if (session.revision != expectedRevision) throw StateError('stale');
    final stream = session.messageStream;
    final revision = await chat.commitCardScriptStream(
      stream.copyWith(
        chatMetadata: {...stream.chatMetadata, 'variables': values},
      ),
      expectedRevision: expectedRevision,
      isCurrent: () => _current(requestCurrent),
    );
    _check(requestCurrent);
    return revision;
  }

  Future<Object?> _readVariables(
    Map<String, Object?> params,
    int sourceIndex,
    bool Function() requestCurrent,
  ) async {
    ChatCardScriptHost._keys(params, const {'target'});
    final target = ChatCardScriptHost._map(params['target']);
    final type = target['type'];
    if (type is! String) throw StateError('invalid');
    _check(requestCurrent);
    final session = _session!;
    Map<String, Object?> values;
    switch (type) {
      case 'chat':
        ChatCardScriptHost._keys(target, const {'type'});
        values = Map<String, Object?>.of(session.messageStream.chatVariables);
      case 'message':
        ChatCardScriptHost._keys(target, const {
          'type',
          'message_id',
          'swipe_id',
        });
        final messageId = target['message_id'];
        final swipeId = target['swipe_id'];
        if (messageId is! int || swipeId is! int) {
          throw StateError('invalid');
        }
        final record = session.messageStream.messageAt(messageId);
        if (record == null ||
            swipeId < 0 ||
            swipeId >= record.variables.length) {
          throw StateError('stale');
        }
        values = Map<String, Object?>.of(record.variables[swipeId]);
      case 'global':
        ChatCardScriptHost._keys(target, const {'type'});
        final reader = readScopedVariables;
        if (reader == null) throw StateError('unavailable');
        values = await reader(type);
      case 'character':
        ChatCardScriptHost._keys(target, const {'type'});
        final reader = readScopedVariables;
        if (reader != null) {
          values = await reader(type);
        } else {
          final active = chat.readActiveVariableSnapshot(session.id);
          values =
              active
                  ?.values[VariableAddress.character(
                    session.promptCharacter.id,
                  )]
                  ?.entries ??
              (throw StateError('unavailable'));
        }
      case 'preset' || 'script' || 'extension':
        final key = _scriptScopeKey(type, target);
        final table = _scriptVariables[key];
        if (table == null) {
          values = <String, Object?>{};
        } else if (table is Map<String, Object?>) {
          values = Map<String, Object?>.of(table);
        } else {
          throw StateError('invalid');
        }
      default:
        throw StateError('invalid');
    }
    _check(requestCurrent);
    final safe = ChatCardScriptHost._safe(values);
    if (type == 'global' || type == 'character') {
      _sharedVariableSnapshots[type] = safe;
    }
    return {'variables': safe};
  }

  Future<Object?> _replaceVariables(
    Map<String, Object?> params,
    int sourceIndex,
    String documentId,
    bool Function() requestCurrent,
    Future<void> requestRevoked,
  ) async {
    ChatCardScriptHost._keys(params, const {
      'target',
      'variables',
      'opId',
      'expectedRevision',
    });
    final target = ChatCardScriptHost._map(params['target']);
    final type = target['type'];
    final opId = params['opId'];
    final expectedRevision = params['expectedRevision'];
    if (type is! String ||
        opId is! String ||
        opId.isEmpty ||
        opId.length > 128 ||
        expectedRevision is! int ||
        expectedRevision < 0) {
      throw StateError('invalid');
    }
    final values = ChatCardScriptHost._safe(
      ChatCardScriptHost._map(params['variables']),
    );
    _check(requestCurrent);
    switch (type) {
      case 'chat':
        ChatCardScriptHost._keys(target, const {'type'});
        return _write(
          'vars.set',
          {
            'target': target,
            'variables': values,
            'opId': opId,
            'expectedRevision': expectedRevision,
          },
          sourceIndex,
          documentId,
          requestCurrent,
          revoked: requestRevoked,
        );
      case 'message':
        ChatCardScriptHost._keys(target, const {
          'type',
          'message_id',
          'swipe_id',
        });
        final messageId = target['message_id'];
        final swipeId = target['swipe_id'];
        if (messageId is! int || swipeId is! int) {
          throw StateError('invalid');
        }
        final writer = writeMessageVariables;
        if (writer == null) throw StateError('unavailable');
        final session = _session!;
        if (session.revision != expectedRevision) throw StateError('stale');
        final record = session.messageStream.messageAt(messageId);
        if (record == null ||
            swipeId < 0 ||
            swipeId >= record.variables.length) {
          throw StateError('stale');
        }
        final revision = await writer(
          session.id,
          record.id,
          swipeId,
          expectedRevision: expectedRevision,
          opId: opId,
          values: values,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        if (revision == null) throw StateError('stale');
        return {'revision': revision};
      case 'global' || 'character':
        ChatCardScriptHost._keys(target, const {'type'});
        final writer = writeScopedVariables;
        if (writer == null) throw StateError('unavailable');
        final digest = sha256
            .convert(
              utf8.encode(jsonEncode(ChatCardScriptHost._canonical(params))),
            )
            .toString();
        final key = (documentId, opId);
        final session = _session!;
        return _serializeWrite<Object?>(
          session,
          (current) async {
            final receipt = _receipts[key];
            if (receipt != null) {
              if (receipt.digest != digest) throw StateError('conflict');
              return {'revision': receipt.revision};
            }
            if (_receipts.length >= 256) throw StateError('limit');
            if (session.revision != expectedRevision) throw StateError('stale');
            final revision = await writer(
              type,
              values,
              opId: opId,
              expectedRevision: expectedRevision,
              isCurrent: current,
              revoked: requestRevoked,
            );
            _check(current);
            if (revision != expectedRevision ||
                session.revision != expectedRevision) {
              throw StateError('stale');
            }
            _sharedVariableSnapshots[type] = values;
            _receipts[key] = (digest: digest, revision: expectedRevision);
            return {'revision': expectedRevision};
          },
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
      case 'preset' || 'script' || 'extension':
        final key = _scriptScopeKey(type, target);
        final session = _session!;
        if (session.revision != expectedRevision) throw StateError('stale');
        final source = session.messageStream.messageAt(sourceIndex);
        if (source == null) throw StateError('stale');
        final candidateId = source.candidateIdAt(source.swipeId);
        if (candidateId == null) throw StateError('stale');
        final revision = await _writeScriptScope(
          key,
          values,
          opId: opId,
          expectedRevision: expectedRevision,
          sourceIndex: sourceIndex,
          sourceId: source.id,
          candidateId: candidateId,
          sourceSwipeId: source.swipeId,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        return {'revision': revision};
      default:
        throw StateError('invalid');
    }
  }

  /// 从 nyx.sqlite 预读取当前会话的卡片 localStorage 快照，供首帧同步注入。
  Future<void> prepareStorage() => _storagePreparation ??= _prepareStorage();

  Future<void> _prepareStorage() async {
    if (!_current()) return;
    final repo = storageRepository;
    final session = _session;
    if (repo == null || session == null) return;
    try {
      final loaded = await repo
          .readAll(session.id)
          .timeout(const Duration(seconds: 3));
      if (_current()) {
        _localStorage = Map<String, String>.unmodifiable(loaded);
        _storageReady = true;
        _storageNeedsReset = false;
      }
    } on Object {
      // 展示可以继续，写入必须等到权威读取成功，不能把读失败伪装为空表。
      _storageNeedsReset = true;
    }
  }

  Future<Object?> _handleStorage(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) {
    if (requestCurrent == null) throw StateError('unavailable');
    final frozen = Map<String, Object?>.of(params);
    final next = _storageWrites.then(
      (_) => _writeStorage(method, frozen, requestCurrent),
    );
    _storageWrites = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Object?> _writeStorage(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    _check(requestCurrent);
    final epoch = params['expectedEpoch'];
    if (epoch is! int || epoch != _storageEpoch) throw StateError('stale');
    await prepareStorage();
    _check(requestCurrent);
    final session = _session!;
    final repo = storageRepository;
    if (repo == null) throw StateError('unavailable');
    if (method == 'storage.reset') {
      ChatCardScriptHost._keys(params, const {'expectedEpoch'});
      // A reset is serialized after all earlier writes, including a write whose
      // reply was lost. Never unlock using the old in-memory table.
      _storageNeedsReset = true;
      try {
        final loaded = await repo.readAll(session.id);
        _check(requestCurrent);
        _localStorage = Map<String, String>.unmodifiable(loaded);
        _storageRevision++;
        _storageReady = true;
        _storageNeedsReset = false;
        return {
          'entries': Map<String, String>.of(_localStorage),
          'revision': _storageRevision,
          'ready': true,
          'needsReset': false,
        };
      } on Object {
        _storageNeedsReset = true;
        rethrow;
      }
    }
    if (!_storageReady || _storageNeedsReset) {
      throw StateError('storage_needs_reset');
    }
    final revision = params['expectedRevision'];
    if (revision is! int || revision != _storageRevision) {
      throw StateError('stale');
    }
    final map = Map<String, String>.of(_localStorage);
    final Future<void> Function() persist;
    switch (method) {
      case 'storage.set':
        ChatCardScriptHost._keys(params, const {
          'key',
          'value',
          'expectedEpoch',
          'expectedRevision',
        });
        final key = params['key'];
        final value = params['value'];
        if (key is! String || value is! String || key.isEmpty) {
          throw StateError('invalid');
        }
        map[key] = value;
        persist = () => repo.setItem(session.id, key, value);
      case 'storage.remove':
        ChatCardScriptHost._keys(params, const {
          'key',
          'expectedEpoch',
          'expectedRevision',
        });
        final key = params['key'];
        if (key is! String || key.isEmpty) throw StateError('invalid');
        map.remove(key);
        persist = () => repo.removeItem(session.id, key);
      case 'storage.clear':
        ChatCardScriptHost._keys(params, const {
          'expectedEpoch',
          'expectedRevision',
        });
        map.clear();
        persist = () => repo.clear(session.id);
      default:
        throw StateError('unavailable');
    }
    try {
      await persist();
      _check(requestCurrent);
      _localStorage = Map<String, String>.unmodifiable(map);
      _storageRevision++;
      return {'ok': true, 'revision': _storageRevision};
    } on Object {
      // Persistence may have committed before cancellation/error. Freeze the
      // mirror until reset reads the actual store instead of guessing rollback.
      _storageNeedsReset = true;
      rethrow;
    }
  }
}

String _scriptScopeKey(String type, Map<String, Object?> target) {
  if (type == 'preset') {
    ChatCardScriptHost._keys(target, const {'type'});
    return 'preset';
  }
  final idKey = '${type}_id';
  ChatCardScriptHost._keys(target, {'type', idKey});
  final id = target[idKey];
  if (id is! String || id.isEmpty || id.length > 256) {
    throw StateError('invalid');
  }
  return '$type:$id';
}
