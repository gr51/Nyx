// 将旧候选回复文档转换为独立消息流，并在候选信息中保存各次生成状态。
part of 'chat_session_mapper.dart';

abstract final class _V16Migration {
  // Deliberately independent of the ChatReply class owned by the swipe line.
  // Integration gate: this checkout only supplies v15. These candidate keys
  // must be matched against the swipe owner's real v16 fixture before merge.
  // Expected turn keys: identity/input/visibility/replies/selectedReply;
  // expected reply keys: text/status/failure/routing/resources/sampling.
  static ChatMessageStream read(Map<String, Object?> root, String characterName) {
    final rawTurns = _StreamMapper._list(root['turns'], ChatSessionMapper.maxTurns);
    final turns = <ChatTurn>[];
    final candidates = <List<ChatTurn>>[];
    final selectedIds = <int>[];
    for (final raw in rawTurns) {
      final turn = ChatSessionMapper._object(raw, const {
        'id', 'userText', 'userVisibility', 'assistantVisibility', 'replies', 'selectedReply',
      });
      final replies = _StreamMapper._list(turn['replies'], ChatMessageRecord.maxSwipes);
      final selected = turn['selectedReply'];
      if (replies.isEmpty || selected is! int || selected < 0 || selected >= replies.length) {
        ChatSessionMapper._invalid();
      }
      final parsed = <ChatTurn>[];
      for (var i = 0; i < replies.length; i++) {
        final reply = ChatSessionMapper._object(replies[i], const {
          'assistantText', 'status', 'failure', 'routing', 'resources', 'sampling',
        });
        final value = ChatSessionMapper._readTurn({
          ...turn, ...reply,
          'assistantText': reply['assistantText'],
          'userText': turn['userText'],
        }, 16);
        if (i != selected && value.status == ChatTurnStatus.generating) {
          ChatSessionMapper._invalid();
        }
        parsed.add(value);
      }
      turns.add(parsed[selected]);
      candidates.add(parsed);
      selectedIds.add(selected);
    }
    final base = ChatMessageStream.fromTurns(
      opening: ChatSessionMapper._text(root, 'opening', ChatSessionMapper.maxCharacterText),
      openingVisibility: ChatSessionMapper._enum(ChatMessageVisibility.values, root['openingVisibility']),
      turns: turns, characterName: characterName,
      createdAt: ChatSessionMapper._date(root, 'createdAt'));
    final replacements = <String, ChatMessageRecord>{};
    for (var i = 0; i < turns.length; i++) {
      final link = base.turnLinks[i];
      final old = base.messages[base.indexOfId(link.assistantMessageId)];
      replacements[old.id] = ChatMessageRecord(id: old.id, role: old.role,
        name: old.name, hidden: old.hidden, mes: old.mes, createdAt: old.createdAt,
        swipeId: selectedIds[i], swipes: [for (final reply in candidates[i]) reply.assistantText],
        swipeInfo: [for (final reply in candidates[i]) {
          'status': reply.status.name, 'failure': reply.failure?.name,
          'routing': ChatRoutingMapper.routing(reply.routing),
          'resources': ChatResourceMapper.pins(reply.resourcePins),
          'sampling': ChatSamplingMapper.frozen(reply.sampling),
        }]);
    }
    return base.copyWith(messages: [for (final message in base.messages)
      replacements[message.id] ?? message]);
  }
}
