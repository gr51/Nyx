// 保存有序消息流和旧回合的显式投影关系，合并旧调用者的编辑时保留额外消息与变量。
import 'chat_message.dart';
import 'chat_message_record.dart';
import 'chat_message_visibility.dart';
import 'chat_opaque_data.dart';
import 'chat_reply.dart';
import 'chat_session_failure.dart';
import 'chat_turn.dart';

ChatTurn _freezeLinkState(ChatTurn state) => ChatTurn.withReplies(
  id: state.id,
  userText: '',
  replies: [
    for (final reply in state.replies)
      ChatReply(
        text: '',
        status: reply.status,
        failure: reply.failure,
        routing: reply.routing,
        resourcePins: reply.resourcePins == null
            ? null
            : List.unmodifiable(reply.resourcePins!),
        sampling: reply.sampling,
        variableReleaseRanges: List.unmodifiable(reply.variableReleaseRanges),
      ),
  ],
  assistantCandidateIds: state.hasExplicitAssistantCandidateIds
      ? state.assistantCandidateIds
      : null,
  selectedReply: state.selectedReply,
  userVisibility: state.userVisibility,
  assistantVisibility: state.assistantVisibility,
);

/// Only compatibility state lives here; message bodies live in the stream.
final class ChatTurnLink {
  ChatTurnLink({
    required ChatTurn state,
    required this.userMessageId,
    required this.assistantMessageId,
  }) : state = _freezeLinkState(state);

  final ChatTurn state;
  final String? userMessageId;
  final String assistantMessageId;
  String get firstMessageId => userMessageId ?? assistantMessageId;
}

/// One canonical row in display order. [turn] is null for rows that were never
/// created as a user/assistant pair: narrator/system rows, script-inserted
/// messages and imported orphans. The UI renders those rows directly instead of
/// forcing them into a turn.
final class ChatMessageStreamEntry {
  const ChatMessageStreamEntry({required this.record, required this.turn});

  final ChatMessageRecord record;
  final ChatTurnLink? turn;

  bool get isLinked => turn != null;
  bool get isUserSide => turn?.userMessageId == record.id;
}

final class ChatMessageStream {
  ChatMessageStream({
    required List<ChatMessageRecord> messages,
    this.openingMessageId,
    this.openingVisibility = ChatMessageVisibility.visible,
    List<ChatTurnLink> turnLinks = const [],
    Map<String, Object?> chatMetadata = const {
      'variables': <String, Object?>{},
    },
    Map<String, Object?> characterVariables = const {},
  }) : messages = List<ChatMessageRecord>.unmodifiable(messages),
       chatMetadata = ChatOpaqueData.freeze(
         chatMetadata,
         allowImportSource: true,
       ),
       characterVariables = ChatOpaqueData.freeze(characterVariables) {
    if (messages.length > maxMessages || turnLinks.length > maxTurns) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (this.chatMetadata['variables'] is! Map<String, Object?>) {
      _invalid();
    }
    ChatOpaqueData.checkTotal(
      [
        this.characterVariables,
        for (final message in messages) ...[
          ...message.variables.where(
            (value) => !message.isOpening || value.isNotEmpty,
          ),
          ...message.swipeInfo.where(
            (value) => !message.isOpening || value.isNotEmpty,
          ),
        ],
      ],
      sourceValues: [
        this.chatMetadata,
        for (final message in messages) message.extra,
      ],
    );
    final byId = <String, ChatMessageRecord>{};
    final indices = <String, int>{};
    for (final (index, message) in this.messages.indexed) {
      if (byId.containsKey(message.id) ||
          (message.isOpening && message.id != openingMessageId)) {
        _invalid();
      }
      byId[message.id] = message;
      indices[message.id] = index;
    }
    _messageIndices = Map<String, int>.unmodifiable(indices);
    this.turnLinks = List<ChatTurnLink>.unmodifiable([
      for (final link in turnLinks)
        _bindLegacyLink(link, byId[link.assistantMessageId]),
    ]);
    final used = <String>{};
    final opening = openingMessageId;
    if (opening != null) {
      final message = byId[opening];
      if (message == null ||
          message.role != ChatMessageRole.assistant ||
          !_matches(message, openingVisibility)) {
        _invalid();
      }
      used.add(opening);
    } else if (openingVisibility != ChatMessageVisibility.visible) {
      _invalid();
    }
    final turnIds = <String>{};
    var lastIndex = -1;
    for (final link in this.turnLinks) {
      final userId = link.userMessageId;
      final assistant = byId[link.assistantMessageId];
      final assistantIndex = indexOfId(link.assistantMessageId);
      if (!turnIds.add(link.state.id) ||
          !used.add(link.assistantMessageId) ||
          assistant == null ||
          assistant.role != ChatMessageRole.assistant ||
          link.state.assistantCandidateIds.any(
            (id) => !assistant.candidateIds.contains(id),
          ) ||
          assistantIndex <= lastIndex ||
          !_matches(assistant, link.state.assistantVisibility)) {
        _invalid();
      }
      if (userId == null) {
        if (link.state.userVisibility != ChatMessageVisibility.deleted) {
          _invalid();
        }
      } else {
        final user = byId[userId];
        final userIndex = indexOfId(userId);
        if (!used.add(userId) ||
            user == null ||
            user.role != ChatMessageRole.user ||
            userIndex <= lastIndex ||
            assistantIndex <= userIndex ||
            !_matches(user, link.state.userVisibility)) {
          _invalid();
        }
      }
      lastIndex = assistantIndex;
    }
  }

  static const maxTurns = 1024;
  static const maxMessages = maxTurns * 2 + 1;
  final List<ChatMessageRecord> messages;
  final String? openingMessageId;
  final ChatMessageVisibility openingVisibility;
  // 索引只属于当前不可变流；增删或重排后由新流重新构造。
  late final Map<String, int> _messageIndices;
  late final List<ChatTurnLink> turnLinks;
  final Map<String, Object?> chatMetadata;
  final Map<String, Object?> characterVariables;

  /// 旧调用者没有候选身份时只在首次链接按记录原位置绑定；已有身份不重算。
  static ChatTurnLink _bindLegacyLink(
    ChatTurnLink link,
    ChatMessageRecord? message,
  ) {
    final state = link.state;
    if (state.hasExplicitAssistantCandidateIds || message == null) return link;
    final List<String> ids;
    if (state.replies.length == message.swipes.length &&
        state.selectedReply == message.swipeId) {
      ids = message.candidateIds;
    } else if (state.replies.length == 1) {
      ids = [message.candidateIds[message.swipeId]];
    } else {
      _invalid();
    }
    return ChatTurnLink(
      state: ChatTurn.withReplies(
        id: state.id,
        userText: '',
        replies: state.replies,
        assistantCandidateIds: ids,
        selectedReply: state.selectedReply,
        userVisibility: state.userVisibility,
        assistantVisibility: state.assistantVisibility,
      ),
      userMessageId: link.userMessageId,
      assistantMessageId: link.assistantMessageId,
    );
  }

  Map<String, Object?> get chatVariables =>
      chatMetadata['variables']! as Map<String, Object?>;

  /// External message IDs are current array indices, never these stable IDs.
  ChatMessageRecord? messageAt(int index) =>
      index < 0 || index >= messages.length ? null : messages[index];
  int indexOfId(String id) => _messageIndices[id] ?? -1;
  ChatMessageRecord? get opening =>
      openingMessageId == null ? null : messageAt(indexOfId(openingMessageId!));

  List<ChatTurn> projectTurns() =>
      List<ChatTurn>.unmodifiable(turnLinks.map(_projectTurn));

  /// 单个链接的只读回合投影，供按身份写入时读取当前候选状态。
  ChatTurn projectTurnAt(int index) => _projectTurn(turnLinks[index]);

  /// Canonical order of every stored record, each annotated with its turn when
  /// the row belongs to one. Unlinked rows keep `turn == null`; they are still
  /// real messages and must stay visible and addressable by index.
  List<ChatMessageStreamEntry> projectEntries() {
    final links = <String, ChatTurnLink>{};
    for (final link in turnLinks) {
      if (link.userMessageId case final String id) links[id] = link;
      links[link.assistantMessageId] = link;
    }
    return List<ChatMessageStreamEntry>.unmodifiable([
      for (final record in messages)
        if (record.id != openingMessageId)
          ChatMessageStreamEntry(record: record, turn: links[record.id]),
    ]);
  }

  ChatTurn _projectTurn(ChatTurnLink link) {
    final userId = link.userMessageId;
    final user = userId == null ? null : messages[indexOfId(userId)];
    final assistant = messages[indexOfId(link.assistantMessageId)];
    final states = link.state.replies;
    final aligned = states.length == assistant.swipes.length;
    final stateCandidateIds = link.state.assistantCandidateIds;
    final statesById = {
      for (var i = 0; i < states.length; i++) stateCandidateIds[i]: states[i],
    };
    // 旧链接可能只保存选中候选的状态；身份不匹配的正文不继承授权。
    return ChatTurn.withReplies(
      id: link.state.id,
      userText: user?.mes ?? '',
      replies: [
        for (final (index, text) in assistant.swipes.indexed)
          if (statesById.containsKey(assistant.candidateIds[index]))
            aligned
                ? statesById[assistant.candidateIds[index]]!.withText(text)
                : statesById[assistant.candidateIds[index]]!
                      .withText(text)
                      .withVariableReleaseRanges(const [])
          else
            ChatReply(
              text: text,
              status: text.trim().isEmpty
                  ? ChatTurnStatus.stopped
                  : ChatTurnStatus.complete,
            ),
      ],
      assistantCandidateIds: assistant.candidateIds,
      selectedReply: assistant.swipeId,
      userVisibility: link.state.userVisibility,
      assistantVisibility: link.state.assistantVisibility,
    );
  }

  /// Explicit legacy adapter. Names and dates missing in old versions use
  /// session-level values, never the current clock or random identifiers.
  factory ChatMessageStream.fromTurns({
    required String opening,
    required ChatMessageVisibility openingVisibility,
    required List<ChatTurn> turns,
    required String characterName,
    required DateTime createdAt,
  }) {
    final messages = <ChatMessageRecord>[
      ChatMessageRecord.opening(
        id: 'msg-opening',
        role: ChatMessageRole.assistant,
        name: characterName,
        hidden: !openingVisibility.includedInHistory,
        mes: opening,
        createdAt: createdAt,
      ),
    ];
    final links = <ChatTurnLink>[];
    for (final turn in turns) {
      final userId = 'msg-${turn.id}-user';
      final assistantId = 'msg-${turn.id}-assistant';
      messages.add(
        ChatMessageRecord(
          id: userId,
          role: ChatMessageRole.user,
          name: '',
          hidden: !turn.userVisibility.includedInHistory,
          mes: turn.userText,
          createdAt: createdAt,
        ),
      );
      messages.add(
        ChatMessageRecord(
          id: assistantId,
          role: ChatMessageRole.assistant,
          name: characterName,
          hidden: !turn.assistantVisibility.includedInHistory,
          mes: turn.assistantText,
          swipes: [for (final reply in turn.replies) reply.text],
          candidateIds: turn.assistantCandidateIds,
          swipeId: turn.selectedReply,
          createdAt: createdAt,
        ),
      );
      links.add(
        ChatTurnLink(
          state: turn,
          userMessageId: userId,
          assistantMessageId: assistantId,
        ),
      );
    }
    return ChatMessageStream(
      messages: messages,
      openingMessageId: 'msg-opening',
      openingVisibility: openingVisibility,
      turnLinks: links,
    );
  }

  /// Reconcile legacy UI state without rebuilding or losing unprojected data.
  ChatMessageStream reconcile({
    required String opening,
    required ChatMessageVisibility openingVisibility,
    required List<ChatTurn> turns,
    required String characterName,
    required DateTime createdAt,
  }) {
    final linksByTurn = {for (final link in turnLinks) link.state.id: link};
    final boundTurns = <ChatTurn>[];
    for (final turn in turns) {
      final oldLink = linksByTurn[turn.id];
      if (turn.hasExplicitAssistantCandidateIds || oldLink == null) {
        boundTurns.add(turn);
        continue;
      }
      final old = messages[indexOfId(oldLink.assistantMessageId)];
      // 旧编辑入口没有携带身份时，只允许原位置不变的更新或显式整侧删除。
      final List<String> ids;
      if (turn.assistantVisibility == ChatMessageVisibility.deleted &&
          turn.replies.length == 1) {
        ids = [old.candidateIds[old.swipeId]];
      } else if (turn.replies.length == old.swipes.length) {
        ids = old.candidateIds;
      } else {
        _invalid();
      }
      boundTurns.add(
        ChatTurn.withReplies(
          id: turn.id,
          userText: turn.userText,
          replies: turn.replies,
          assistantCandidateIds: ids,
          selectedReply: turn.selectedReply,
          userVisibility: turn.userVisibility,
          assistantVisibility: turn.assistantVisibility,
        ),
      );
    }
    final fresh = ChatMessageStream.fromTurns(
      opening: opening,
      openingVisibility: openingVisibility,
      turns: boundTurns,
      characterName: characterName,
      createdAt: createdAt,
    );
    final replacements = <String, ChatMessageRecord>{};
    final links = <ChatTurnLink>[];
    final retained = <String>{};
    var lastExistingTurnIndex = -1;
    final oldBound = {
      ?openingMessageId,
      for (final link in turnLinks) ...[
        ?link.userMessageId,
        link.assistantMessageId,
      ],
    };
    String merge(
      String freshId,
      String? oldId,
      ChatMessageVisibility visibility,
      ChatMessageVisibility? previousVisibility, {
      bool multiSwipe = false,
    }) {
      final next = fresh.messages[fresh.indexOfId(freshId)];
      final old = oldId == null ? null : messageAt(indexOfId(oldId));
      final ChatMessageRecord value;
      if (old == null) {
        value = next;
      } else if (multiSwipe) {
        final deleted =
            visibility == ChatMessageVisibility.deleted &&
            previousVisibility != ChatMessageVisibility.deleted;
        value = ChatMessageRecord(
          id: old.id,
          role: old.role,
          name: old.name,
          hidden: next.hidden,
          mes: next.mes,
          createdAt: old.createdAt,
          swipes: next.swipes,
          candidateIds: next.candidateIds,
          swipeId: next.swipeId,
          variables: deleted
              ? const []
              : [
                  for (final candidateId in next.candidateIds)
                    old.candidateIds.contains(candidateId)
                        ? old.variables[old.candidateIds.indexOf(candidateId)]
                        : const <String, Object?>{},
                ],
          swipeInfo: deleted
              ? const []
              : [
                  for (final candidateId in next.candidateIds)
                    old.candidateIds.contains(candidateId)
                        ? old.swipeInfo[old.candidateIds.indexOf(candidateId)]
                        : const <String, Object?>{},
                ],
          extra: old.extra,
        );
      } else {
        value = old.withLegacyText(
          next.mes,
          hidden: next.hidden,
          deleted:
              visibility == ChatMessageVisibility.deleted &&
              previousVisibility != ChatMessageVisibility.deleted,
        );
      }
      replacements[value.id] = value;
      retained.add(value.id);
      return value.id;
    }

    final openingId = openingMessageId == null && opening.isEmpty
        ? null
        : merge(
            'msg-opening',
            openingMessageId,
            openingVisibility,
            this.openingVisibility,
          );
    for (final link in fresh.turnLinks) {
      final old = linksByTurn[link.state.id];
      final oldAssistantIndex = old == null
          ? -1
          : indexOfId(old.assistantMessageId);
      if (oldAssistantIndex >= 0 &&
          oldAssistantIndex <= lastExistingTurnIndex) {
        _invalid();
      }
      if (oldAssistantIndex >= 0) lastExistingTurnIndex = oldAssistantIndex;
      links.add(
        ChatTurnLink(
          state: link.state,
          userMessageId: old != null && old.userMessageId == null
              ? null
              : merge(
                  link.userMessageId!,
                  old?.userMessageId,
                  link.state.userVisibility,
                  old?.state.userVisibility,
                ),
          assistantMessageId: merge(
            link.assistantMessageId,
            old?.assistantMessageId,
            link.state.assistantVisibility,
            old?.state.assistantVisibility,
            multiSwipe: true,
          ),
        ),
      );
    }
    final result = <ChatMessageRecord>[];
    final ordered = replacements.values.toList(growable: false);
    var cursor = 0;
    for (final message in messages) {
      if (!oldBound.contains(message.id)) {
        result.add(message);
      } else if (retained.contains(message.id)) {
        while (cursor < ordered.length && ordered[cursor].id != message.id) {
          result.add(ordered[cursor++]);
        }
        if (cursor == ordered.length) {
          _invalid();
        }
        result.add(ordered[cursor++]);
      }
    }
    result.addAll(ordered.skip(cursor));
    // Reordering existing turns is outside the legacy UI contract; reject it
    // rather than silently move hidden/system messages to another position.
    return ChatMessageStream(
      messages: result,
      openingMessageId: openingId,
      openingVisibility: openingVisibility,
      turnLinks: links,
      chatMetadata: chatMetadata,
      characterVariables: characterVariables,
    );
  }

  /// Removes the selected reply and its own variables together. All remaining
  /// swipe tables follow their candidate, even when two replies share text.
  ChatMessageStream removeSelectedReply(String turnId) {
    final link = turnLinks.firstWhere((link) => link.state.id == turnId);
    final id = link.assistantMessageId;
    final message = messages[indexOfId(id)];
    final removed = message.swipeId;
    if (message.swipes.length < 2) _invalid();
    final state = _projectTurn(link).deleteReply();
    final texts = [...message.swipes]..removeAt(removed);
    final candidateIds = [...message.candidateIds]..removeAt(removed);
    final variables = [...message.variables]..removeAt(removed);
    final info = [...message.swipeInfo]..removeAt(removed);
    final selected = state.selectedReply;
    final next = ChatMessageRecord(
      id: id,
      role: message.role,
      name: message.name,
      hidden: message.hidden,
      createdAt: message.createdAt,
      mes: texts[selected],
      swipes: texts,
      candidateIds: candidateIds,
      swipeId: selected,
      variables: variables,
      swipeInfo: info,
      extra: message.extra,
    );
    return copyWith(
      messages: [
        for (final record in messages) record.id == id ? next : record,
      ],
      turnLinks: [
        for (final item in turnLinks)
          identical(item, link)
              ? ChatTurnLink(
                  state: state,
                  userMessageId: item.userMessageId,
                  assistantMessageId: id,
                )
              : item,
      ],
    );
  }

  ChatMessageStream copyWith({
    List<ChatMessageRecord>? messages,
    String? openingMessageId,
    bool clearOpeningMessageId = false,
    ChatMessageVisibility? openingVisibility,
    List<ChatTurnLink>? turnLinks,
    Map<String, Object?>? chatMetadata,
    Map<String, Object?>? characterVariables,
  }) => ChatMessageStream(
    messages: messages ?? this.messages,
    openingMessageId: clearOpeningMessageId
        ? null
        : (openingMessageId ?? this.openingMessageId),
    openingVisibility: openingVisibility ?? this.openingVisibility,
    turnLinks: turnLinks ?? this.turnLinks,
    chatMetadata: chatMetadata ?? this.chatMetadata,
    characterVariables: characterVariables ?? this.characterVariables,
  );

  static bool _matches(
    ChatMessageRecord message,
    ChatMessageVisibility visibility,
  ) =>
      message.hidden == !visibility.includedInHistory &&
      (visibility != ChatMessageVisibility.deleted ||
          message.swipes.every((text) => text.isEmpty));

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);

  @override
  String toString() => 'ChatMessageStream(${messages.length}, <redacted>)';
}
