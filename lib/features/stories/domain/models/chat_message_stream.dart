// 保存有序消息流和旧回合的显式投影关系，合并旧调用者的编辑时保留额外消息与变量。
import 'chat_message.dart';
import 'chat_message_record.dart';
import 'chat_message_visibility.dart';
import 'chat_opaque_data.dart';
import 'chat_reply.dart';
import 'chat_session_failure.dart';
import 'chat_turn.dart';

/// Only compatibility state lives here; message bodies live in the stream.
final class ChatTurnLink {
  ChatTurnLink({required ChatTurn state, required this.userMessageId,
    required this.assistantMessageId}) : state = ChatTurn.withReplies(
      id: state.id,
      userText: '',
      replies: [for (final reply in state.replies) reply.withText('')],
      selectedReply: state.selectedReply,
      userVisibility: state.userVisibility,
      assistantVisibility: state.assistantVisibility,
    );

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
    Map<String, Object?> chatMetadata = const {'variables': <String, Object?>{}},
    Map<String, Object?> characterVariables = const {},
  }) : messages = List<ChatMessageRecord>.unmodifiable(messages),
       turnLinks = List<ChatTurnLink>.unmodifiable(turnLinks),
       chatMetadata = ChatOpaqueData.freeze(chatMetadata),
       characterVariables = ChatOpaqueData.freeze(characterVariables) {
    if (messages.length > maxMessages || turnLinks.length > maxTurns) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (this.chatMetadata['variables'] is! Map<String, Object?>) {
      _invalid();
    }
    ChatOpaqueData.checkTotal([
      this.chatMetadata, this.characterVariables,
      for (final message in messages) ...[
        message.extra, ...message.variables, ...message.swipeInfo,
      ],
    ]);
    final byId = <String, ChatMessageRecord>{};
    for (final message in messages) {
      if (byId.containsKey(message.id)) {
        _invalid();
      }
      byId[message.id] = message;
    }
    final used = <String>{};
    final opening = openingMessageId;
    if (opening != null) {
      final message = byId[opening];
      if (message == null || message.role != ChatMessageRole.assistant ||
          !_matches(message, openingVisibility)) {
        _invalid();
      }
      used.add(opening);
    } else if (openingVisibility != ChatMessageVisibility.visible) {
      _invalid();
    }
    final turnIds = <String>{};
    var lastIndex = -1;
    for (final link in turnLinks) {
      final userId = link.userMessageId;
      final assistant = byId[link.assistantMessageId];
      final assistantIndex = indexOfId(link.assistantMessageId);
      if (!turnIds.add(link.state.id) || !used.add(link.assistantMessageId) ||
          assistant == null || assistant.role != ChatMessageRole.assistant ||
          assistantIndex <= lastIndex || !_matches(assistant, link.state.assistantVisibility)) {
        _invalid();
      }
      if (userId == null) {
        if (link.state.userVisibility != ChatMessageVisibility.deleted) _invalid();
      } else {
        final user = byId[userId];
        final userIndex = indexOfId(userId);
        if (!used.add(userId) || user == null || user.role != ChatMessageRole.user ||
            userIndex <= lastIndex || assistantIndex <= userIndex ||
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
  final List<ChatTurnLink> turnLinks;
  final Map<String, Object?> chatMetadata;
  final Map<String, Object?> characterVariables;

  Map<String, Object?> get chatVariables =>
      chatMetadata['variables']! as Map<String, Object?>;

  /// External message IDs are current array indices, never these stable IDs.
  ChatMessageRecord? messageAt(int index) =>
      index < 0 || index >= messages.length ? null : messages[index];
  int indexOfId(String id) => messages.indexWhere((message) => message.id == id);
  ChatMessageRecord? get opening =>
      openingMessageId == null ? null : messageAt(indexOfId(openingMessageId!));

  List<ChatTurn> projectTurns() => List<ChatTurn>.unmodifiable(
    turnLinks.map(_projectTurn),
  );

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
    // 旧链接可能只保存了选中候选的状态；其余正文不继承已有授权。
    return ChatTurn.withReplies(
      id: link.state.id,
      userText: user?.mes ?? '',
      replies: [
        for (final (index, text) in assistant.swipes.indexed)
          if (aligned)
            states[index].withText(text)
          else if (index == assistant.swipeId)
            states[link.state.selectedReply].withText(text).withMvuRanges(const [])
          else
            ChatReply(
              text: text,
              status: text.trim().isEmpty
                  ? ChatTurnStatus.stopped
                  : ChatTurnStatus.complete,
            ),
      ],
      selectedReply: assistant.swipeId,
      userVisibility: link.state.userVisibility,
      assistantVisibility: link.state.assistantVisibility,
    );
  }

  /// Explicit legacy adapter. Names and dates missing in old versions use
  /// session-level values, never the current clock or random identifiers.
  factory ChatMessageStream.fromTurns({required String opening,
    required ChatMessageVisibility openingVisibility,
    required List<ChatTurn> turns, required String characterName,
    required DateTime createdAt}) {
    final messages = <ChatMessageRecord>[
      ChatMessageRecord(id: 'msg-opening', role: ChatMessageRole.assistant,
        name: characterName, hidden: !openingVisibility.includedInHistory,
        mes: opening, createdAt: createdAt),
    ];
    final links = <ChatTurnLink>[];
    for (final turn in turns) {
      final userId = 'msg-${turn.id}-user';
      final assistantId = 'msg-${turn.id}-assistant';
      messages.add(ChatMessageRecord(id: userId, role: ChatMessageRole.user,
        name: '', hidden: !turn.userVisibility.includedInHistory,
        mes: turn.userText, createdAt: createdAt));
      messages.add(ChatMessageRecord(id: assistantId, role: ChatMessageRole.assistant,
        name: characterName, hidden: !turn.assistantVisibility.includedInHistory,
        mes: turn.assistantText,
        swipes: [for (final reply in turn.replies) reply.text],
        swipeId: turn.selectedReply,
        createdAt: createdAt));
      links.add(ChatTurnLink(state: turn, userMessageId: userId,
        assistantMessageId: assistantId));
    }
    return ChatMessageStream(messages: messages, openingMessageId: 'msg-opening',
      openingVisibility: openingVisibility, turnLinks: links);
  }

  /// Reconcile legacy UI state without rebuilding or losing unprojected data.
  ChatMessageStream reconcile({required String opening,
    required ChatMessageVisibility openingVisibility, required List<ChatTurn> turns,
    required String characterName, required DateTime createdAt}) {
    final fresh = ChatMessageStream.fromTurns(opening: opening,
      openingVisibility: openingVisibility, turns: turns,
      characterName: characterName, createdAt: createdAt);
    final replacements = <String, ChatMessageRecord>{};
    final linksByTurn = {for (final link in turnLinks) link.state.id: link};
    final links = <ChatTurnLink>[];
    final retained = <String>{};
    final oldBound = {?openingMessageId,
      for (final link in turnLinks) ...[?link.userMessageId, link.assistantMessageId]};
    String merge(String freshId, String? oldId, ChatMessageVisibility visibility,
        ChatMessageVisibility? previousVisibility, {bool multiSwipe = false}) {
      final next = fresh.messages[fresh.indexOfId(freshId)];
      final old = oldId == null ? null : messageAt(indexOfId(oldId));
      final ChatMessageRecord value;
      if (old == null) {
        value = next;
      } else if (multiSwipe &&
          (next.swipes.length > 1 || old.swipes.length > 1)) {
        final deleted = visibility == ChatMessageVisibility.deleted &&
            previousVisibility != ChatMessageVisibility.deleted;
        value = ChatMessageRecord(
          id: old.id, role: old.role, name: old.name,
          hidden: next.hidden, mes: next.mes, createdAt: old.createdAt,
          swipes: next.swipes, swipeId: next.swipeId,
          variables: deleted ? const [] : old.variables.take(next.swipes.length).toList(),
          swipeInfo: deleted ? const [] : old.swipeInfo.take(next.swipes.length).toList(),
          extra: old.extra,
        );
      } else {
        value = old.withLegacyText(next.mes,
          hidden: next.hidden, deleted: visibility == ChatMessageVisibility.deleted &&
            previousVisibility != ChatMessageVisibility.deleted);
      }
      replacements[value.id] = value;
      retained.add(value.id);
      return value.id;
    }
    final openingId = openingMessageId == null && opening.isEmpty ? null :
      merge('msg-opening', openingMessageId, openingVisibility, this.openingVisibility);
    for (final link in fresh.turnLinks) {
      final old = linksByTurn[link.state.id];
      links.add(ChatTurnLink(state: link.state,
        userMessageId: old != null && old.userMessageId == null
            ? null
            : merge(link.userMessageId!, old?.userMessageId,
                link.state.userVisibility, old?.state.userVisibility),
        assistantMessageId: merge(link.assistantMessageId, old?.assistantMessageId,
          link.state.assistantVisibility, old?.state.assistantVisibility,
          multiSwipe: true)));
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
    return ChatMessageStream(messages: result, openingMessageId: openingId,
      openingVisibility: openingVisibility, turnLinks: links,
      chatMetadata: chatMetadata, characterVariables: characterVariables);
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
    final variables = [...message.variables]..removeAt(removed);
    final info = [...message.swipeInfo]..removeAt(removed);
    final selected = state.selectedReply;
    final next = ChatMessageRecord(
      id: id, role: message.role, name: message.name, hidden: message.hidden,
      createdAt: message.createdAt, mes: texts[selected], swipes: texts,
      swipeId: selected, variables: variables, swipeInfo: info, extra: message.extra,
    );
    return copyWith(
      messages: [for (final record in messages) record.id == id ? next : record],
      turnLinks: [for (final item in turnLinks)
        identical(item, link)
            ? ChatTurnLink(state: state, userMessageId: item.userMessageId, assistantMessageId: id)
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

  static bool _matches(ChatMessageRecord message, ChatMessageVisibility visibility) =>
      message.hidden == !visibility.includedInHistory &&
      (visibility != ChatMessageVisibility.deleted ||
        message.swipes.every((text) => text.isEmpty));

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);

  @override
  String toString() => 'ChatMessageStream(${messages.length}, <redacted>)';
}
