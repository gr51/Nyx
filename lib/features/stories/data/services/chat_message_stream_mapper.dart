// 严格读写有界消息流，复用会话字段校验并保存正文以外的回合兼容状态。
part of 'chat_session_mapper.dart';

abstract final class _StreamMapper {
  static Map<String, Object?> write(ChatMessageStream stream) {
    final turns = {for (final turn in stream.projectTurns()) turn.id: turn};
    return {
      'openingMessageId': stream.openingMessageId,
      'openingVisibility': stream.openingVisibility.name,
      'chatMetadata': stream.chatMetadata,
      'characterVariables': stream.characterVariables,
      'messages': [
        for (final m in stream.messages)
          {
            'id': m.id,
            'role': m.role.name,
            'name': m.name,
            'hidden': m.hidden,
            'mes': m.mes,
            'swipes': m.swipes,
            'swipeId': m.swipeId,
            'candidateIds': m.candidateIds,
            'variables': m.variables,
            'swipeInfo': m.swipeInfo,
            'extra': m.extra,
            'createdAt': m.createdAt.toUtc().toIso8601String(),
          },
      ],
      'turnLinks': [
        for (final link in stream.turnLinks)
          _writeLink(link, turns[link.state.id]!),
      ],
    };
  }

  static Map<String, Object?> _writeLink(ChatTurnLink link, ChatTurn state) => {
    'id': state.id,
    'userMessageId': link.userMessageId,
    'assistantMessageId': link.assistantMessageId,
    'assistantCandidateIds': state.assistantCandidateIds,
    'status': state.status.name,
    'failure': state.failure?.name,
    'userVisibility': state.userVisibility.name,
    'assistantVisibility': state.assistantVisibility.name,
    'routing': ChatRoutingMapper.routing(state.routing),
    'resources': ChatResourceMapper.pins(state.resourcePins),
    'sampling': ChatSamplingMapper.frozen(state.sampling),
    if (state.replies.length > 1 ||
        state.replies.any((reply) => reply.variableReleaseRanges.isNotEmpty))
      'replyStates': [
        for (final reply in state.replies)
          {
            'status': reply.status.name,
            'failure': reply.failure?.name,
            'routing': ChatRoutingMapper.routing(reply.routing),
            'resources': ChatResourceMapper.pins(reply.resourcePins),
            'sampling': ChatSamplingMapper.frozen(reply.sampling),
            // 沿用既有存档键；领域模型只接收中性的回复变量释放区间。
            if (reply.variableReleaseRanges.isNotEmpty)
              'mvuRanges': [
                for (final range in reply.variableReleaseRanges)
                  {'start': range.start, 'end': range.end},
              ],
          },
      ],
  };

  static ChatMessageStream read(
    Map<String, Object?> root, {
    required bool allowAssistantOnly,
    required bool stableCandidateIds,
  }) {
    final openingId = root['openingMessageId'];
    if (openingId != null && openingId is! String) {
      ChatSessionMapper._invalid();
    }
    final records = _list(root['messages'], ChatMessageStream.maxMessages);
    final messages = [
      for (final raw in records)
        _readMessage(
          raw,
          stableCandidateIds: stableCandidateIds,
          isOpening: raw is Map<String, Object?> && raw['id'] == openingId,
        ),
    ];
    final byId = {for (final message in messages) message.id: message};
    final links = <ChatTurnLink>[];
    for (final raw in _list(root['turnLinks'], ChatSessionMapper.maxTurns)) {
      if (raw is! Map<String, Object?>) {
        ChatSessionMapper._invalid();
      }
      final hasReplyStates = raw.containsKey('replyStates');
      final entry = ChatSessionMapper._object(raw, {
        'id',
        'userMessageId',
        'assistantMessageId',
        'status',
        'failure',
        'userVisibility',
        'assistantVisibility',
        'routing',
        'resources',
        'sampling',
        if (hasReplyStates) 'replyStates',
        if (stableCandidateIds) 'assistantCandidateIds',
      });
      final userId = entry['userMessageId'];
      final user = byId[userId];
      final assistant = byId[entry['assistantMessageId']];
      if (assistant == null ||
          (userId == null ? !allowAssistantOnly : user == null)) {
        ChatSessionMapper._invalid();
      }
      final candidateIds = stableCandidateIds
          ? _candidateIds(entry['assistantCandidateIds'])
          : (hasReplyStates
                ? assistant.candidateIds
                : [assistant.candidateIds[assistant.swipeId]]);
      final userText = user?.mes ?? '';
      final ChatTurn turnState;
      if (hasReplyStates) {
        final rawStates = _list(entry['replyStates'], ChatTurn.maxReplies);
        if (rawStates.length != assistant.swipes.length ||
            candidateIds.length != rawStates.length ||
            candidateIds.indexed.any(
              (entry) => entry.$2 != assistant.candidateIds[entry.$1],
            )) {
          ChatSessionMapper._invalid();
        }
        final userVis = ChatSessionMapper._enum(
          ChatMessageVisibility.values,
          entry['userVisibility'],
        );
        final assistantVis = ChatSessionMapper._enum(
          ChatMessageVisibility.values,
          entry['assistantVisibility'],
        );
        final id = ChatSessionMapper._text(entry, 'id', 160, nonempty: true);
        if (ChatSessionMapper._turnId.stringMatch(id) != id) {
          ChatSessionMapper._invalid();
        }
        final replies = <ChatReply>[
          for (var i = 0; i < rawStates.length; i++)
            _readReplyState(rawStates[i], assistant.swipes[i], assistantVis),
        ];
        if ((userVis == ChatMessageVisibility.deleted && userText.isNotEmpty) ||
            (assistantVis == ChatMessageVisibility.deleted &&
                (replies.length != 1 || replies.single.text.isNotEmpty))) {
          ChatSessionMapper._invalid();
        }
        turnState = ChatTurn.withReplies(
          id: id,
          userText: userText,
          replies: replies,
          assistantCandidateIds: candidateIds,
          selectedReply: assistant.swipeId,
          userVisibility: userVis,
          assistantVisibility: assistantVis,
        );
      } else {
        if (candidateIds.length != 1 ||
            candidateIds.single != assistant.candidateIds[assistant.swipeId]) {
          ChatSessionMapper._invalid();
        }
        final legacy = ChatSessionMapper._readTurn(
          {...entry, 'userText': userText, 'assistantText': assistant.mes},
          15,
          assistantOnly: userId == null,
          hasAttachments:
              user != null &&
              ChatImageAttachment.fromExtra(user.extra).isNotEmpty,
        );
        turnState = ChatTurn.withReplies(
          id: legacy.id,
          userText: legacy.userText,
          replies: legacy.replies,
          assistantCandidateIds: candidateIds,
          userVisibility: legacy.userVisibility,
          assistantVisibility: legacy.assistantVisibility,
        );
      }
      links.add(
        ChatTurnLink(
          state: turnState,
          userMessageId: user?.id,
          assistantMessageId: assistant.id,
        ),
      );
    }
    return ChatMessageStream(
      messages: messages,
      turnLinks: links,
      openingMessageId: openingId as String?,
      openingVisibility: ChatSessionMapper._enum(
        ChatMessageVisibility.values,
        root['openingVisibility'],
      ),
      chatMetadata: _map(root['chatMetadata']),
      characterVariables: _map(root['characterVariables']),
    );
  }

  static ChatReply _readReplyState(
    Object? raw,
    String text,
    ChatMessageVisibility visibility,
  ) {
    if (raw is! Map<String, Object?>) {
      ChatSessionMapper._invalid();
    }
    // 旧单区间与多区间存档在数据边界转换，具体片段内容由插件解释。
    final hasRange = raw.containsKey('mvuRange');
    final hasRanges = raw.containsKey('mvuRanges');
    final fields = ChatSessionMapper._object(raw, {
      'status',
      'failure',
      'routing',
      'resources',
      'sampling',
      if (hasRange) 'mvuRange',
      if (hasRanges) 'mvuRanges',
    });
    final reply = ChatSessionMapper._reply(
      {...fields, 'assistantText': text},
      16,
      visibility,
    );
    if (!hasRange && !hasRanges) return reply;
    if ((hasRange && hasRanges) ||
        visibility == ChatMessageVisibility.deleted) {
      ChatSessionMapper._invalid();
    }

    // 对照原始候选正文验证偏移；旧单区间中的空标记不代表已授权正文。
    final rawRanges = hasRange
        ? [fields['mvuRange']]
        : _list(fields['mvuRanges'], ChatReply.maxVariableReleaseRanges);
    final ranges = <ReplyVariableReleaseRange>[];
    var previousEnd = 0;
    for (final rawRange in rawRanges) {
      final range = ChatSessionMapper._object(rawRange, const {'start', 'end'});
      final start = range['start'];
      final end = range['end'];
      if (start is! int ||
          end is! int ||
          start < previousEnd ||
          end < start ||
          end > text.length ||
          (!hasRange && end == start)) {
        ChatSessionMapper._invalid();
      }
      if (end > start) ranges.add((start: start, end: end));
      previousEnd = end;
    }
    return reply.withVariableReleaseRanges(ranges);
  }

  static ChatMessageRecord _readMessage(
    Object? raw, {
    required bool stableCandidateIds,
    required bool isOpening,
  }) {
    final m = ChatSessionMapper._object(raw, {
      'id',
      'role',
      'name',
      'hidden',
      'mes',
      'swipes',
      'swipeId',
      'variables',
      'swipeInfo',
      'extra',
      'createdAt',
      if (stableCandidateIds) 'candidateIds',
    });
    final limit = isOpening ? null : ChatMessageRecord.maxSwipes;
    final swipes = _list(m['swipes'], limit);
    final variables = _list(m['variables'], limit);
    final info = _list(m['swipeInfo'], limit);
    final selected = m['swipeId'];
    final hidden = m['hidden'];
    if (swipes.any((s) => s is! String) ||
        selected is! int ||
        hidden is! bool ||
        variables.length != swipes.length ||
        info.length != swipes.length) {
      ChatSessionMapper._invalid();
    }
    return isOpening
        ? ChatMessageRecord.opening(
            id: ChatSessionMapper._text(m, 'id', 160),
            role: ChatSessionMapper._enum(ChatMessageRole.values, m['role']),
            name: ChatSessionMapper._text(m, 'name', null),
            hidden: hidden,
            mes: ChatSessionMapper._text(m, 'mes', null),
            swipes: swipes.cast<String>(),
            swipeId: selected,
            candidateIds: stableCandidateIds
                ? _candidateIds(m['candidateIds'], swipes.length)
                : null,
            variables: [for (final v in variables) _map(v)],
            swipeInfo: [for (final v in info) _map(v)],
            extra: _map(m['extra']),
            createdAt: ChatSessionMapper._date(m, 'createdAt'),
          )
        : ChatMessageRecord(
            id: ChatSessionMapper._text(m, 'id', 160),
            role: ChatSessionMapper._enum(ChatMessageRole.values, m['role']),
            name: ChatSessionMapper._text(m, 'name', null),
            hidden: hidden,
            mes: ChatSessionMapper._text(
              m,
              'mes',
              ChatSessionMapper.maxAssistantText,
            ),
            swipes: swipes.cast<String>(),
            swipeId: selected,
            candidateIds: stableCandidateIds
                ? _candidateIds(m['candidateIds'])
                : null,
            variables: [for (final v in variables) _map(v)],
            swipeInfo: [for (final v in info) _map(v)],
            extra: _map(m['extra']),
            createdAt: ChatSessionMapper._date(m, 'createdAt'),
          );
  }

  static List<String> _candidateIds(
    Object? raw, [
    int limit = ChatMessageRecord.maxSwipes,
  ]) {
    final values = _list(raw, limit);
    if (values.any((value) => value is! String)) {
      ChatSessionMapper._invalid();
    }
    return values.cast<String>();
  }

  static Map<String, Object?> _map(Object? raw) {
    if (raw is! Map<String, Object?>) {
      ChatSessionMapper._invalid();
    }
    return raw;
  }

  static List<Object?> _list(Object? raw, int? limit) {
    if (raw is! List<Object?>) {
      ChatSessionMapper._invalid();
    }
    if (limit != null && raw.length > limit) {
      ChatSessionMapper._tooLarge();
    }
    return raw;
  }
}
