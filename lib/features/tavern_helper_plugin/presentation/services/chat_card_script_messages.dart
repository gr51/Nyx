// 承载卡片脚本的消息 RPC：快照、chat.set/vars.set 写入、结构变更与候选身份校验。
part of 'chat_card_script_host.dart';

/// 消息读写与结构变更的私有实现，租约、回执和候选归属校验保持原样。
extension ChatCardScriptMessages on ChatCardScriptHost {
  /// 旧会话只存了选中开场时补齐原卡候选；不重跑正则，也不覆盖编辑过的开场。
  Future<void> prepareMessages() async {
    _check();
    final session = _session!;
    final stream = session.messageStream;
    final opening = stream.opening;
    final choices = session.openingChoices;
    if (opening == null ||
        stream.messages.length != 1 ||
        stream.turnLinks.isNotEmpty ||
        opening.swipes.length != 1 ||
        choices.length <= 1 ||
        choices.length > ChatMessageRecord.maxSwipes ||
        stream.openingVisibility == ChatMessageVisibility.deleted) {
      return;
    }
    final selected = choices.indexOf(opening.mes);
    if (selected < 0) return;
    final candidateIds = <String>[];
    for (var index = 0; index < choices.length; index++) {
      candidateIds.add(
        index == selected
            ? opening.candidateIds.single
            : ChatCandidateIdentity.fresh([
                ...opening.candidateIds,
                ...candidateIds,
              ]),
      );
    }
    final record = ChatMessageRecord(
      id: opening.id,
      role: opening.role,
      name: opening.name,
      hidden: opening.hidden,
      mes: opening.mes,
      createdAt: opening.createdAt,
      swipes: choices,
      candidateIds: candidateIds,
      swipeId: selected,
      variables: [
        for (var i = 0; i < choices.length; i++)
          i == selected ? opening.selectedVariables : <String, Object?>{},
      ],
      swipeInfo: [
        for (var i = 0; i < choices.length; i++)
          i == selected ? opening.selectedInfo : <String, Object?>{},
      ],
      extra: opening.extra,
    );
    final expected = session.revision;
    await _serializeWrite<int>(
      session,
      (current) => chat.commitCardScriptStream(
        stream,
        updates: [record],
        expectedRevision: expected,
        isCurrent: () => current() && session.revision == expected,
      ),
      isCurrent: _current,
      revoked: ChatCardScriptHost._neverRevoked,
    );
  }

  /// The explicit allowlist excludes provider settings, credentials, global
  /// variables and plugin grants. Message indices are the canonical stream's
  /// array indices, including unprojected and hidden records.
  Map<String, Object?> snapshot() {
    _check();
    final session = _session!;
    final stream = session.messageStream;
    final completedTurnId = chat.completedReplyTurnId;
    final completedLink = stream.turnLinks
        .where((link) => link.state.id == completedTurnId)
        .firstOrNull;
    final generatingTurn = session.turns
        .where((turn) => turn.status == ChatTurnStatus.generating)
        .lastOrNull;
    final generatingLink = stream.turnLinks
        .where((link) => link.state.id == generatingTurn?.id)
        .firstOrNull;
    final active = chat.readActiveVariableSnapshot(session.id);
    final global =
        _sharedVariableSnapshots['global'] ??
        active?.values[VariableAddress.global()]?.entries;
    final characterAddress = VariableAddress.character(
      session.promptCharacter.id,
    );
    final character =
        _sharedVariableSnapshots['character'] ??
        active?.values[characterAddress]?.entries;
    return {
      'revision': session.revision,
      'messages': [
        for (final record in stream.messages)
          {
            'name': record.name,
            'role': record.role.value,
            'is_hidden': record.hidden,
            'swipe_id': record.swipeId,
            'swipes': record.swipes,
            'swipes_data': record.variables,
            'swipes_info': record.swipeInfo,
          },
      ],
      // Use the persisted table, not a derived MVU projection that would be
      // replayed twice when a script replaces the chat table.
      'variables': {
        'chat': stream.chatVariables,
        'global': ?global,
        'character': ?character,
        ..._scriptVariables,
      },
      'localStorage': Map<String, String>.of(_localStorage),
      'localStorageState': {
        'epoch': _storageEpoch,
        'revision': _storageRevision,
        'ready': _storageReady,
        'needsReset': _storageNeedsReset,
      },
      'context': {
        'chatId': session.id,
        'characterCatalog': [
          {
            'id': session.promptCharacter.id,
            'name': session.promptCharacter.name,
          },
        ],
        'chatHistory': [
          for (final item in chat.sessions.where(
            (value) => value.character.id == session.character.id,
          ))
            {
              'file_name': '${item.id}.jsonl',
              'ch_name': item.character.name,
              'character_name': item.character.name,
              'avatar_url': '${item.character.id}.png',
              'date': item.updatedAt.toIso8601String(),
              'title': item.customTitle ?? item.id,
            },
        ],
        'composer': {
          'text': chat.draft,
          'draftRevision': session.draftRevision,
        },
        'characterId': session.promptCharacter.id,
        'userName': session.macros.userName,
        'characterName': session.promptCharacter.name,
        'characterData': {
          ..._currentCharacterData,
          'name': session.promptCharacter.name,
          'avatar': _characterAvatar,
          'chat': session.id,
        },
        'characterAvatar': _characterAvatar,
        'personaId': session.persona?.id,
        'personaName': session.persona?.name,
        'personaAvatar': session.persona?.avatarId,
        'chatCompletionSettings': _chatCompletionSettings,
        'saving': session.saving,
        'chatMessageIndices': _chatMessageIndices(stream),
        // 完成序号来自真实生成收尾；流式占位和变量保存都不能伪装成收到新回复。
        'generation': {
          'busy': chat.busy,
          'completedSerial': chat.completedReplySerial,
          'completedMessageIndex': completedLink == null
              ? null
              : stream.indexOfId(completedLink.assistantMessageId),
          'generatingMessageIndex': generatingLink == null
              ? null
              : stream.indexOfId(generatingLink.assistantMessageId),
        },
        'helperPluginId': TavernHelperPluginIds.manifestId,
        'pluginCatalog': ?_packageCatalog,
        'modelProviders': ?_modelProviders,
        'worldbooks': _worldbookSnapshot(),
        'worldbookSettings': TavernResourceDtoMapper.lorebookSettings(
          session.worldbookSettings,
        ),
        // 文档重建后桥用该表恢复各脚本的按钮，缺失时为空。
        'script_buttons': _scriptButtons,
      },
    };
  }

  bool _sourceMatches(int index, ChatMessageRecord source) {
    final current = _session!.messageStream.messageAt(index);
    return current?.id == source.id && current?.swipeId == source.swipeId;
  }

  Future<Object?> _write(
    String method,
    Map<String, Object?> input,
    int sourceIndex,
    String documentId,
    bool Function() requestCurrent, {
    ChatCardScriptRequestContext? structuralRequest,
    Future<void>? revoked,
    bool canWriteCandidateVariables = false,
  }) {
    _check(requestCurrent);
    // 已提交的队列任务在保存期间独占会话写入；后来的请求立即得到 busy，
    // 不能排在挂起保存之后假装已决定结果。
    if (_writing) throw StateError('busy');
    final session = _session!;
    final source = session.messageStream.messageAt(sourceIndex);
    if (source == null) throw StateError('stale');
    final params = ChatCardScriptHost._safe(input);
    return _serializeWrite<Object?>(
      session,
      (current) => _writeInQueue(
        method,
        params,
        sourceIndex,
        source,
        documentId,
        current,
        structuralRequest: structuralRequest,
        canWriteCandidateVariables: canWriteCandidateVariables,
      ),
      isCurrent: requestCurrent,
      revoked:
          revoked ??
          structuralRequest?.revoked ??
          ChatCardScriptHost._neverRevoked,
    );
  }

  Future<Object?> _writeInQueue(
    String method,
    Map<String, Object?> params,
    int sourceIndex,
    ChatMessageRecord source,
    String documentId,
    bool Function() requestCurrent, {
    ChatCardScriptRequestContext? structuralRequest,
    required bool canWriteCandidateVariables,
  }) async {
    _check(requestCurrent);
    final opId = params['opId'];
    final expected = params['expectedRevision'];
    if (opId is! String ||
        opId.isEmpty ||
        opId.length > 128 ||
        expected is! int ||
        expected < 0) {
      throw StateError('invalid');
    }
    final session = _session!;
    final stream = session.messageStream;
    final queuedSource = stream.messageAt(sourceIndex);
    if (queuedSource == null ||
        queuedSource.id != source.id ||
        queuedSource.swipeId != source.swipeId ||
        queuedSource.candidateIdAt(queuedSource.swipeId) !=
            source.candidateIdAt(source.swipeId)) {
      throw StateError('stale');
    }
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              ChatCardScriptHost._canonical({
                'method': method,
                'params': params,
                // 候选身份会因脚本整体替换 swipes 而轮换；回执摘要只绑定
                // 源消息位置与稳定消息 ID，才能让同一 opId 的精确重放幂等。
                'source': [sourceIndex, source.id],
              }),
            ),
          ),
        )
        .toString();
    final key = (documentId, opId);
    final receipt = _receipts[key];
    if (receipt != null) {
      if (receipt.digest != digest) throw StateError('conflict');
      return {'revision': receipt.revision};
    }
    if (_receipts.length >= 256) throw StateError('limit');
    if (_writing) throw StateError('busy');
    if (session.revision != expected) throw StateError('stale');
    if (!chat.canEditMessages) throw StateError('busy');
    if (structuralRequest != null) {
      final revision = await _commitStructural(
        method,
        params,
        expected,
        structuralRequest,
        source,
      );
      _receipts[key] = (digest: digest, revision: revision);
      return {'revision': revision};
    }
    var next = stream;
    final updates = <ChatMessageRecord>[];
    if (method == 'vars.set') {
      ChatCardScriptHost._keys(params, const {
        'target',
        'variables',
        'opId',
        'expectedRevision',
      });
      final target = ChatCardScriptHost._map(params['target']);
      final values = ChatCardScriptHost._safe(
        ChatCardScriptHost._map(params['variables']),
      );
      switch (target['type']) {
        case 'chat':
          ChatCardScriptHost._keys(target, const {'type'});
          next = stream.copyWith(
            chatMetadata: {...stream.chatMetadata, 'variables': values},
          );
        case 'message':
          ChatCardScriptHost._keys(target, const {
            'type',
            'message_id',
            'swipe_id',
          });
          if (target['message_id'] is! int ||
              target['swipe_id'] is! int ||
              target['message_id'] != sourceIndex ||
              target['swipe_id'] != source.swipeId) {
            throw StateError('unavailable');
          }
          updates.add(
            _patch(source, {'data': values}, sourceIndex, sourceIndex),
          );
        default:
          throw StateError('unavailable');
      }
    } else {
      ChatCardScriptHost._keys(params, const {
        'messages',
        'options',
        'opId',
        'expectedRevision',
      });
      final options = ChatCardScriptHost._map(
        params['options'] ?? <String, Object?>{},
      );
      ChatCardScriptHost._keys(options, const {'refresh'});
      if (!const {
        'none',
        'affected',
        'all',
      }.contains(options['refresh'] ?? 'affected')) {
        throw StateError('invalid');
      }
      final patches = params['messages'];
      if (patches is! List || patches.isEmpty || patches.length > 128) {
        throw StateError('invalid');
      }
      final seen = <int>{};
      for (final item in patches) {
        final patch = ChatCardScriptHost._map(item);
        final index = patch['message_id'];
        if (index is! int || !seen.add(index)) throw StateError('invalid');
        final old = stream.messageAt(index);
        if (old == null) throw StateError('invalid');
        updates.add(
          _patch(
            old,
            patch,
            index,
            sourceIndex,
            canWriteCandidateVariables: canWriteCandidateVariables,
          ),
        );
      }
    }
    bool current() =>
        _current(requestCurrent) &&
        session.revision == expected &&
        session.messageStream.indexOfId(source.id) == sourceIndex &&
        session.messageStream
                .messageAt(sourceIndex)
                ?.candidateIdAt(source.swipeId) ==
            source.candidateIdAt(source.swipeId);
    _writing = true;
    try {
      final revision = await chat.commitCardScriptStream(
        next,
        updates: updates,
        expectedRevision: expected,
        isCurrent: current,
      );
      _receipts[key] = (digest: digest, revision: revision);
      return {'revision': revision};
    } finally {
      _writing = false;
    }
  }

  Future<int> _commitStructural(
    String method,
    Map<String, Object?> params,
    int expectedRevision,
    ChatCardScriptRequestContext request,
    ChatMessageRecord source,
  ) async {
    final keys = switch (method) {
      'chat.create' => {'messages'},
      'chat.delete' => {'message_ids'},
      'chat.rotate' => {'begin', 'middle', 'end'},
      _ => throw StateError('unavailable'),
    };
    ChatCardScriptHost._keys(params, {
      ...keys,
      'options',
      'opId',
      'expectedRevision',
    });
    if (!keys.every(params.containsKey)) throw StateError('invalid');
    _check(request.isCurrent);
    final session = _session!;
    final before = session.messageStream;
    const planner = ChatCardStructuralPlan();
    final ChatMessageStream next;
    try {
      final options = params['options'] ?? const <String, Object?>{};
      MessageApiMapper.refreshOptions(
        options,
        insertion: method == 'chat.create',
      );
      final count = before.messages.length;
      next = switch (method) {
        'chat.create' => planner.create(
          before,
          _newMessages(params['messages'], session),
          insertBefore: MessageApiMapper.insertionIndex(
            ChatCardScriptHost._map(options),
            count,
          ),
        ),
        'chat.delete' => planner.delete(
          before,
          MessageApiMapper.deletionIds(params['message_ids'], count),
        ),
        'chat.rotate' => planner.rotate(
          before,
          begin: MessageApiMapper.integer(params['begin']),
          middle: MessageApiMapper.integer(params['middle']),
          end: MessageApiMapper.integer(params['end']),
        ),
        _ => throw StateError('unavailable'),
      };
    } on MessageApiFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ChatSessionFailure {
      throw StateError('invalid');
    }
    // The current script mirror requires an increasing durable revision.
    if (identical(next, before)) throw StateError('unavailable');
    final confirm = confirmStructural;
    if (confirm == null) throw StateError('unavailable');
    final beforeIds = before.messages
        .map((message) => message.id)
        .toList(growable: false);
    final afterIds = next.messages
        .map((message) => message.id)
        .toList(growable: false);
    final affected = <String>{
      ...beforeIds.where((id) => !afterIds.contains(id)),
      ...afterIds.where((id) => !beforeIds.contains(id)),
    };
    if (method == 'chat.rotate') {
      for (var index = 0; index < beforeIds.length; index++) {
        if (beforeIds[index] != afterIds[index]) {
          affected.add(beforeIds[index]);
          affected.add(afterIds[index]);
        }
      }
    }
    final approved = await confirm(
      ChatCardStructuralRequestProposal._(
        method: method,
        expectedRevision: expectedRevision,
        affectedMessageIds: affected.toList(growable: false),
        beforeMessageIds: beforeIds,
        afterMessageIds: afterIds,
        newMessages: [
          for (final message in next.messages)
            if (!beforeIds.contains(message.id))
              ChatCardStructuralMessageSummary(
                role: message.role.value,
                name: message.name,
                hidden: message.hidden,
                text: message.mes,
                swipeCount: message.swipes.length,
              ),
        ],
      ),
      isCurrent: request.isCurrent,
      revoked: request.revoked,
    );
    _check(request.isCurrent);
    if (!approved) throw StateError('denied');
    if (session.revision != expectedRevision ||
        !_sourceMatches(request.messageIndex, source)) {
      throw StateError('stale');
    }
    _writing = true;
    try {
      final revision = await chat.commitCardScriptStructure(
        next,
        sessionId: session.id,
        expectedRevision: expectedRevision,
        sourceIndex: request.messageIndex,
        sourceId: source.id,
        sourceSwipeId: source.swipeId,
        isCurrent: request.isCurrent,
      );
      if (revision != expectedRevision + 1 ||
          session.revision != revision ||
          session.savedRevision != revision ||
          session.saveFailed) {
        throw StateError('save_failed');
      }
      return revision;
    } finally {
      _writing = false;
    }
  }

  ChatMessageRecord _patch(
    ChatMessageRecord old,
    Map<String, Object?> patch,
    int index,
    int sourceIndex, {
    bool canWriteCandidateVariables = false,
  }) {
    ChatCardScriptHost._keys(patch, const {
      'message_id',
      'message',
      'name',
      'role',
      'is_hidden',
      'swipe_id',
      'swipes',
      'swipes_data',
      'swipes_info',
      'data',
      'extra',
    });
    if (patch.containsKey('role') && patch['role'] != old.role.value) {
      throw StateError('unavailable');
    }
    try {
      final decoded = MessageApiMapper.patch({...patch, 'message_id': index});
      final texts = [...(decoded.swipes ?? old.swipes)];
      if (texts.isEmpty) throw StateError('invalid');
      if (texts.length != old.swipes.length) throw StateError('unavailable');
      final swipe = decoded.swipeId ?? old.swipeId;
      if (swipe < 0 || swipe >= texts.length) throw StateError('invalid');
      final text = decoded.message;
      if (text != null) {
        if (decoded.swipes != null && texts[swipe] != text) {
          throw StateError('invalid');
        }
        texts[swipe] = text;
      }
      final canWriteData = index == sourceIndex && swipe == old.swipeId;
      // 仅原生租约与消息变量写授权允许批量写入；沿用本次 CAS 读到的稳定候选身份。
      final variables = _candidateMaps(
        old.variables,
        decoded.swipesData,
        decoded.variables,
        swipe,
        canWriteData || canWriteCandidateVariables,
        allCandidates: canWriteCandidateVariables,
      );
      final info = _candidateMaps(
        old.swipeInfo,
        decoded.swipeInfo,
        decoded.extra,
        swipe,
        canWriteData,
      );
      final hidden = decoded.hidden ?? old.hidden;
      final changedIndexes = <int>[
        for (var i = 0; i < texts.length; i++)
          if (texts[i] != old.swipes[i]) i,
      ];
      final textChanged = changedIndexes.isNotEmpty;
      final textOnlyEdit =
          textChanged &&
          hidden == old.hidden &&
          swipe == old.swipeId &&
          changedIndexes.every((index) => index == old.swipeId);
      if (hidden != old.hidden || swipe != old.swipeId || textChanged) {
        _checkProjection(old, texts, swipe, textOnlyEdit: textOnlyEdit);
      }
      return ChatMessageRecord(
        id: old.id,
        role: old.role,
        name: decoded.name ?? old.name,
        hidden: hidden,
        mes: texts[swipe],
        createdAt: old.createdAt,
        swipes: texts,
        // 同长度或增长的候选数组仍按原位置对应；只有缩短没有来源映射时
        // 才整体换新身份，避免正文编辑丢掉已有候选的授权与回合元数据。
        candidateIds: ChatCandidateIdentity.forSlotUpdate(
          old.candidateIds,
          texts.length,
        ),
        swipeId: swipe,
        variables: variables,
        swipeInfo: info,
        extra: old.extra,
      );
    } on MessageApiFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ChatSessionFailure {
      throw StateError('invalid');
    }
  }

  void _checkProjection(
    ChatMessageRecord old,
    List<String> texts,
    int swipe, {
    required bool textOnlyEdit,
  }) {
    final stream = _session!.messageStream;
    if (stream.openingMessageId == old.id &&
        stream.openingVisibility == ChatMessageVisibility.deleted) {
      throw StateError('unavailable');
    }
    for (final link in stream.turnLinks) {
      if (link.userMessageId == old.id) {
        if (link.state.userVisibility == ChatMessageVisibility.deleted ||
            texts[swipe].trim().isEmpty ||
            (_session.restoredTurnId == link.state.id &&
                texts[swipe].trim() != _session.draft.trim())) {
          // The owner does not update draft/restoredTurnId, and the legacy
          // single-reply codec requires a nonblank live user message.
          throw StateError('unavailable');
        }
      }
      if (link.assistantMessageId != old.id) continue;
      final changesText = [
        for (var i = 0; i < texts.length; i++)
          if (texts[i] != old.swipes[i]) i,
      ].isNotEmpty;
      // The owner's replacement helper uses positional reply state. A legacy
      // selected-only projection cannot safely attribute edited state to every
      // candidate, but switching swipes or visibility only moves the source.
      if (link.state.assistantVisibility == ChatMessageVisibility.deleted ||
          (changesText && link.state.replies.length != old.swipes.length)) {
        throw StateError('unavailable');
      }
      for (var i = 0; i < texts.length; i++) {
        if (texts[i] == old.swipes[i]) continue;
        // 正文清空无法同步旧回合的 complete 状态，编码边界会拒绝整份存档。
        if (texts[i].trim().isEmpty) throw StateError('unavailable');
        final reply = link.state.replies[i];
        final nextStatus = texts[i].trim().isEmpty
            ? ChatTurnStatus.stopped
            : ChatTurnStatus.complete;
        // 正文编辑保留回复状态和冻结元数据；swipe/显隐仍执行原限制。
        if (!textOnlyEdit &&
            (reply.status != nextStatus ||
                reply.failure != null ||
                reply.routing != null ||
                reply.resourcePins != null ||
                reply.sampling != null)) {
          throw StateError('unavailable');
        }
      }
    }
  }
}

List<ChatMessageRecord> _newMessages(Object? input, ChatSession session) {
  final raw = MessageApiMapper.list(input, 128);
  if (raw.isEmpty) throw StateError('invalid');
  for (final item in raw) {
    final value = ChatCardScriptHost._map(item);
    ChatCardScriptHost._keys(value, const {
      'name',
      'role',
      'is_hidden',
      'message',
      'data',
      'extra',
      'swipe_id',
      'swipes',
      'swipes_data',
      'swipes_info',
    });
    if (!const {'system', 'user', 'assistant'}.contains(value['role']) ||
        (value.containsKey('is_hidden') && value['is_hidden'] is! bool) ||
        (value.containsKey('message') && value['message'] is! String)) {
      throw StateError('invalid');
    }
  }
  final createdAt = DateTime.now().toUtc();
  return [
    for (final draft in MessageApiMapper.drafts(raw))
      _newMessage(draft, session, createdAt),
  ];
}

ChatMessageRecord _newMessage(
  MessageApiDraft draft,
  ChatSession session,
  DateTime createdAt,
) {
  final patch = draft.patch;
  final texts = patch.swipes ?? [patch.message!];
  final swipe = patch.swipeId ?? 0;
  if (swipe < 0 ||
      swipe >= texts.length ||
      (patch.message != null && patch.message != texts[swipe])) {
    throw StateError('invalid');
  }
  return ChatMessageRecord(
    id: 'msg-card-${newOpaqueId()}',
    role: draft.role,
    name:
        patch.name ??
        (draft.role.value == 'user'
            ? session.macros.userName
            : session.character.name),
    hidden: patch.hidden ?? false,
    mes: texts[swipe],
    createdAt: createdAt,
    swipes: texts,
    swipeId: swipe,
    variables: _newCandidateMaps(
      patch.swipesData,
      patch.variables,
      texts.length,
      swipe,
    ),
    swipeInfo: _newCandidateMaps(
      patch.swipeInfo,
      patch.extra,
      texts.length,
      swipe,
    ),
  );
}

List<Map<String, Object?>> _newCandidateMaps(
  List<Map<String, Object?>?>? supplied,
  Map<String, Object?>? selected,
  int count,
  int swipe,
) {
  if (supplied == null) {
    return [for (var i = 0; i < count; i++) i == swipe ? selected ?? {} : {}];
  }
  if (supplied.length != count ||
      supplied.any((value) => value == null) ||
      (selected != null && !_sameJson(supplied[swipe], selected))) {
    throw StateError('invalid');
  }
  return [for (final value in supplied) value!];
}

List<Map<String, Object?>> _candidateMaps(
  List<Map<String, Object?>> old,
  List<Map<String, Object?>?>? supplied,
  Map<String, Object?>? selected,
  int swipe,
  bool canWriteSelected, {
  bool allCandidates = false,
}) {
  if (selected != null && !canWriteSelected) {
    throw StateError('unavailable');
  }
  if (supplied != null &&
      (supplied.length != old.length ||
          supplied.any((value) => value == null))) {
    // Null/absent provenance cannot survive this document model. Never
    // normalize a requested null to an empty map and report success.
    throw StateError('invalid');
  }
  if (supplied != null &&
      selected != null &&
      !_sameJson(supplied[swipe], selected)) {
    throw StateError('invalid');
  }
  final result = [...old];
  if (supplied != null) {
    for (var i = 0; i < old.length; i++) {
      final value = supplied[i]!;
      if (_sameJson(value, old[i])) continue;
      if (!allCandidates && (!canWriteSelected || i != swipe)) {
        throw StateError('unavailable');
      }
      result[i] = value;
    }
  }
  if (selected != null) result[swipe] = selected;
  return result;
}

bool _sameJson(Object? left, Object? right) =>
    jsonEncode(ChatCardScriptHost._canonical(left)) ==
    jsonEncode(ChatCardScriptHost._canonical(right));
