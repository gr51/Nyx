// 严格读写有界消息流，复用会话字段校验并保存正文以外的回合兼容状态。
part of 'chat_session_mapper.dart';

abstract final class _StreamMapper {
  static Map<String, Object?> write(ChatMessageStream stream) => {
    'openingMessageId': stream.openingMessageId,
    'openingVisibility': stream.openingVisibility.name,
    'chatMetadata': stream.chatMetadata,
    'characterVariables': stream.characterVariables,
    'messages': [for (final m in stream.messages) {
      'id': m.id, 'role': m.role.name, 'name': m.name, 'hidden': m.hidden,
      'mes': m.mes, 'swipes': m.swipes, 'swipeId': m.swipeId,
      'variables': m.variables, 'swipeInfo': m.swipeInfo, 'extra': m.extra,
      'createdAt': m.createdAt.toUtc().toIso8601String(),
    }],
    'turnLinks': [for (final link in stream.turnLinks) {
      'id': link.state.id, 'userMessageId': link.userMessageId,
      'assistantMessageId': link.assistantMessageId,
      'status': link.state.status.name, 'failure': link.state.failure?.name,
      'userVisibility': link.state.userVisibility.name,
      'assistantVisibility': link.state.assistantVisibility.name,
      'routing': ChatRoutingMapper.routing(link.state.routing),
      'resources': ChatResourceMapper.pins(link.state.resourcePins),
      'sampling': ChatSamplingMapper.frozen(link.state.sampling),
      if (link.state.replies.length > 1)
        'replyStates': [
          for (final reply in link.state.replies)
            {
              'status': reply.status.name,
              'failure': reply.failure?.name,
              'routing': ChatRoutingMapper.routing(reply.routing),
              'resources': ChatResourceMapper.pins(reply.resourcePins),
              'sampling': ChatSamplingMapper.frozen(reply.sampling),
            },
        ],
    }],
  };

  static ChatMessageStream read(Map<String, Object?> root) {
    final records = _list(root['messages'], ChatMessageStream.maxMessages);
    final messages = [for (final raw in records) _readMessage(raw)];
    final byId = {for (final message in messages) message.id: message};
    final links = <ChatTurnLink>[];
    for (final raw in _list(root['turnLinks'], ChatSessionMapper.maxTurns)) {
      if (raw is! Map<String, Object?>) {
        ChatSessionMapper._invalid();
      }
      final hasReplyStates = raw.containsKey('replyStates');
      final entry = ChatSessionMapper._object(raw, {
        'id', 'userMessageId', 'assistantMessageId', 'status', 'failure',
        'userVisibility', 'assistantVisibility', 'routing', 'resources', 'sampling',
        if (hasReplyStates) 'replyStates',
      });
      final user = byId[entry['userMessageId']];
      final assistant = byId[entry['assistantMessageId']];
      if (user == null || assistant == null) {
        ChatSessionMapper._invalid();
      }
      final ChatTurn turnState;
      if (hasReplyStates) {
        final rawStates = _list(entry['replyStates'], ChatTurn.maxReplies);
        if (rawStates.length != assistant.swipes.length) {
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
            ChatSessionMapper._reply(
              {
                ...ChatSessionMapper._object(rawStates[i], const {
                  'status', 'failure', 'routing', 'resources', 'sampling',
                }),
                'assistantText': assistant.swipes[i],
              },
              16,
              assistantVis,
            ),
        ];
        if ((userVis == ChatMessageVisibility.deleted && user.mes.isNotEmpty) ||
            (assistantVis == ChatMessageVisibility.deleted &&
                (replies.length != 1 || replies.single.text.isNotEmpty))) {
          ChatSessionMapper._invalid();
        }
        turnState = ChatTurn.withReplies(
          id: id,
          userText: user.mes,
          replies: replies,
          selectedReply: assistant.swipeId,
          userVisibility: userVis,
          assistantVisibility: assistantVis,
        );
      } else {
        turnState = ChatSessionMapper._readTurn({
          ...entry, 'userText': user.mes, 'assistantText': assistant.mes,
        }, 15);
      }
      links.add(ChatTurnLink(
        state: turnState,
        userMessageId: user.id,
        assistantMessageId: assistant.id,
      ));
    }
    final openingId = root['openingMessageId'];
    if (openingId != null && openingId is! String) {
      ChatSessionMapper._invalid();
    }
    return ChatMessageStream(messages: messages, turnLinks: links,
      openingMessageId: openingId as String?,
      openingVisibility: ChatSessionMapper._enum(ChatMessageVisibility.values, root['openingVisibility']),
      chatMetadata: _map(root['chatMetadata']), characterVariables: _map(root['characterVariables']));
  }

  static ChatMessageRecord _readMessage(Object? raw) {
    final m = ChatSessionMapper._object(raw, const {'id','role','name','hidden',
      'mes','swipes','swipeId','variables','swipeInfo','extra','createdAt'});
    final swipes = _list(m['swipes'], ChatMessageRecord.maxSwipes);
    final variables = _list(m['variables'], ChatMessageRecord.maxSwipes);
    final info = _list(m['swipeInfo'], ChatMessageRecord.maxSwipes);
    final selected = m['swipeId'];
    final hidden = m['hidden'];
    if (swipes.any((s) => s is! String) || selected is! int || hidden is! bool ||
        variables.length != swipes.length || info.length != swipes.length) {
      ChatSessionMapper._invalid();
    }
    return ChatMessageRecord(id: ChatSessionMapper._text(m, 'id', 160),
      role: ChatSessionMapper._enum(ChatMessageRole.values, m['role']),
      name: ChatSessionMapper._text(m, 'name', ChatMessageRecord.maxNameLength),
      hidden: hidden, mes: ChatSessionMapper._text(m, 'mes', ChatSessionMapper.maxAssistantText),
      swipes: swipes.cast<String>(), swipeId: selected,
      variables: [for (final v in variables) _map(v)],
      swipeInfo: [for (final v in info) _map(v)], extra: _map(m['extra']),
      createdAt: ChatSessionMapper._date(m, 'createdAt'));
  }

  static Map<String, Object?> _map(Object? raw) {
    if (raw is! Map<String, Object?>) {
      ChatSessionMapper._invalid();
    }
    return raw;
  }

  static List<Object?> _list(Object? raw, int limit) {
    if (raw is! List<Object?>) {
      ChatSessionMapper._invalid();
    }
    if (raw.length > limit) {
      ChatSessionMapper._tooLarge();
    }
    return raw;
  }
}
