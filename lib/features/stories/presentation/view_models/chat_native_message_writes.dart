part of 'chat_view_model.dart';

extension ChatNativeMessageWrites on ChatViewModel {
  Future<NyxPluginMessage> insertNativeMessage(
    String sessionId,
    NyxPluginMessage message, {
    int? beforeIndex,
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId || !canEditMessages) {
      throw StateError('当前会话暂时无法编辑消息');
    }
    final stream = session.messageStream;
    final id = 'msg-${newOpaqueId().replaceAll(RegExp(r'[^a-z0-9-]'), '')}';
    final role = ChatMessageRole.values.byName(message.role);
    final texts = message.swipes.isEmpty ? [message.text] : message.swipes;
    RangeError.checkValidIndex(message.swipeIndex, texts, 'swipeIndex');
    final record = ChatMessageRecord(
      id: id,
      role: role,
      name: role == ChatMessageRole.assistant
          ? session.displayCharacterName
          : '',
      hidden: message.hidden,
      mes: texts[message.swipeIndex],
      createdAt: DateTime.now().toUtc(),
      swipes: texts,
      swipeId: message.swipeIndex,
    );
    final index = RangeError.checkValueInInterval(
      beforeIndex ?? stream.messages.length,
      0,
      stream.messages.length,
      'beforeIndex',
    );
    final messages = [...stream.messages]..insert(index, record);
    await _saveNativeStream(
      sessionId,
      stream.copyWith(messages: messages),
      isCurrent: isCurrent,
    );
    return NyxPluginMessage(
      id: id,
      role: role.value,
      text: record.mes,
      swipeIndex: record.swipeId,
      hidden: record.hidden,
      swipes: record.swipes,
    );
  }

  Future<NyxPluginMessage> updateNativeMessage(
    String sessionId,
    String id,
    NyxPluginMessage message, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    if (message.role != old.role.value) throw StateError('不能更改已有消息角色');
    final texts = message.swipes.isEmpty
        ? [
            for (final (index, text) in old.swipes.indexed)
              index == message.swipeIndex ? message.text : text,
          ]
        : message.swipes;
    if (message.swipeIndex < 0 || message.swipeIndex >= texts.length) {
      throw RangeError('swipeIndex');
    }
    final candidateIds = ChatCandidateIdentity.forSlotUpdate(
      old.candidateIds,
      texts.length,
      replaceAll:
          message.swipes.isNotEmpty && !listEquals(message.swipes, old.swipes),
    );
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: message.hidden,
      mes: texts[message.swipeIndex],
      createdAt: old.createdAt,
      swipes: texts,
      candidateIds: candidateIds,
      swipeId: message.swipeIndex,
      variables: [
        for (final id in candidateIds)
          old.candidateIds.contains(id)
              ? old.variables[old.candidateIds.indexOf(id)]
              : const <String, Object?>{},
      ],
      swipeInfo: [
        for (final id in candidateIds)
          old.candidateIds.contains(id)
              ? old.swipeInfo[old.candidateIds.indexOf(id)]
              : const <String, Object?>{},
      ],
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
    return NyxPluginMessage(
      id: id,
      role: updated.role.value,
      text: updated.mes,
      swipeIndex: updated.swipeId,
      hidden: updated.hidden,
      swipes: updated.swipes,
    );
  }

  Future<void> deleteNativeMessage(
    String sessionId,
    String id, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    if (stream.indexOfId(id) < 0) throw StateError('消息 ID 不属于当前会话');
    final openingId = stream.openingMessageId == id
        ? null
        : stream.openingMessageId;
    final removedLink = stream.turnLinks
        .where(
          (link) => link.userMessageId == id || link.assistantMessageId == id,
        )
        .firstOrNull;
    await _saveNativeStream(
      sessionId,
      ChatMessageStream(
        messages: stream.messages.where((item) => item.id != id).toList(),
        openingMessageId: openingId,
        openingVisibility: openingId == null
            ? ChatMessageVisibility.visible
            : stream.openingVisibility,
        turnLinks: stream.turnLinks
            .where((link) => link != removedLink)
            .toList(),
        chatMetadata: stream.chatMetadata,
        characterVariables: stream.characterVariables,
      ),
      // 消息删除和失效的重试关联必须在同一份快照提交。
      clearRestoredTurn:
          removedLink != null && session.restoredTurnId == removedLink.state.id,
      isCurrent: isCurrent,
    );
  }

  Future<void> setNativeMessageHidden(
    String sessionId,
    String id,
    bool hidden, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: hidden,
      mes: old.mes,
      createdAt: old.createdAt,
      swipes: old.swipes,
      candidateIds: old.candidateIds,
      swipeId: old.swipeId,
      variables: old.variables,
      swipeInfo: old.swipeInfo,
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
  }

  Future<void> selectNativeSwipe(
    String sessionId,
    String id,
    int index, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    final selected = old?.selectSwipe(index);
    if (old == null || selected == null) throw StateError('消息或 swipe 不属于当前会话');
    await _saveNativeStream(
      sessionId,
      stream.copyWith(
        messages: [
          for (final item in stream.messages) item.id == id ? selected : item,
        ],
      ),
      isCurrent: isCurrent,
    );
  }

  Future<void> addNativeSwipe(
    String sessionId,
    String id,
    String text, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null ||
        old.role != ChatMessageRole.assistant ||
        old.swipes.length >= ChatMessageRecord.maxSwipes) {
      throw StateError('无法新增此消息的 swipe');
    }
    final swipes = [...old.swipes, text];
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: text,
      createdAt: old.createdAt,
      swipes: swipes,
      candidateIds: [
        ...old.candidateIds,
        ChatCandidateIdentity.fresh(old.candidateIds),
      ],
      swipeId: swipes.length - 1,
      variables: [...old.variables, const {}],
      swipeInfo: [...old.swipeInfo, const {}],
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
  }

  Future<void> replaceNativeMessageVariables(
    String sessionId,
    String messageId,
    Map<String, Object?> values, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messages
        .where((item) => item.id == messageId)
        .firstOrNull;
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    final safe = VariableValues(values).entries;
    final variables = [...old.variables];
    variables[old.swipeId] = safe;
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: old.mes,
      createdAt: old.createdAt,
      swipes: old.swipes,
      candidateIds: old.candidateIds,
      swipeId: old.swipeId,
      variables: variables,
      swipeInfo: old.swipeInfo,
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      stream.copyWith(
        messages: [
          for (final item in stream.messages)
            item.id == messageId ? updated : item,
        ],
      ),
      isCurrent: isCurrent,
    );
  }

  Stream<String> streamNativeRaw(
    String sessionId,
    NyxRawGenerationRequest request, {
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async* {
    if (request.options.tools.isNotEmpty) {
      throw ArgumentError('tools 需要详细生成接口');
    }
    await for (final event in streamNativeRawDetailed(
      sessionId,
      request,
      authorization: authorization,
      token: token,
      isCurrent: isCurrent,
      revoked: revoked,
    )) {
      if (event is ChatTextDelta) yield event.text;
    }
  }
}
