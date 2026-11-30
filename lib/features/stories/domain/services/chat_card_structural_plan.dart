// 规划卡片脚本的消息增删与旋转，凭稳定身份保留原正文、归档和回合关系。
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_message_visibility.dart';
import 'message_api/message_api_failure.dart';
import 'message_api/message_api_host_port.dart';
import 'message_api/message_api_query.dart';

/// 只规划结构变更。新记录留在规范流，不自动绑定为开场或伪造生成回合。
final class ChatCardStructuralPlan implements MessageApiProjectionPort {
  const ChatCardStructuralPlan();

  ChatMessageStream create(
    ChatMessageStream before,
    List<ChatMessageRecord> records, {
    required int insertBefore,
  }) {
    final index = messageApiIndex(
      insertBefore,
      before.messages.length,
      allowEnd: true,
    );
    if (records.length >
        ChatMessageStream.maxMessages - before.messages.length) {
      messageApiFail(MessageApiError.limit);
    }
    final ids = {for (final record in before.messages) record.id};
    for (final record in records) {
      if (!ids.add(record.id)) messageApiFail(MessageApiError.invalid);
    }
    return rebuild(
      before: before,
      messages: [
        ...before.messages.take(index),
        ...records,
        ...before.messages.skip(index),
      ],
    );
  }

  ChatMessageStream delete(ChatMessageStream before, List<int> messageIds) {
    final count = before.messages.length;
    if (messageIds.length > count) messageApiFail(MessageApiError.invalid);
    final indices = <int>{};
    for (final id in messageIds) {
      if (!indices.add(messageApiIndex(id, count))) {
        messageApiFail(MessageApiError.invalid);
      }
    }
    return rebuild(
      before: before,
      messages: [
        for (final (index, record) in before.messages.indexed)
          if (!indices.contains(index)) record,
      ],
    );
  }

  ChatMessageStream rotate(
    ChatMessageStream before, {
    required int begin,
    required int middle,
    required int end,
  }) {
    final records = before.messages;
    final count = records.length;
    final first = messageApiIndex(begin, count, allowEnd: true);
    final pivot = messageApiIndex(middle, count, allowEnd: true);
    final last = messageApiIndex(end, count, allowEnd: true);
    if (first > pivot || pivot > last) messageApiFail(MessageApiError.invalid);
    return rebuild(
      before: before,
      messages: [
        ...records.take(first),
        ...records.sublist(pivot, last),
        ...records.sublist(first, pivot),
        ...records.skip(last),
      ],
    );
  }

  /// 重建时只接受原有记录或相同内容的冻结副本。提交者以当前会话的快照
  /// 作为 [before] 再检查一次，既有消息和投影状态始终取自会话自身。
  @override
  ChatMessageStream rebuild({
    required ChatMessageStream before,
    required List<ChatMessageRecord> messages,
  }) {
    if (messages.length > ChatMessageStream.maxMessages) {
      messageApiFail(MessageApiError.limit);
    }
    final originals = {for (final record in before.messages) record.id: record};
    final positions = <String, int>{};
    final records = <ChatMessageRecord>[];
    for (final (index, planned) in messages.indexed) {
      if (positions.containsKey(planned.id)) {
        messageApiFail(MessageApiError.invalid);
      }
      positions[planned.id] = index;
      final original = originals[planned.id];
      if (original == null &&
          (planned.id == 'msg-opening' || planned.id.startsWith('msg-turn-'))) {
        // These identities belong to the legacy opening/turn adapter.
        messageApiFail(MessageApiError.invalid);
      }
      if (original != null && !_sameRecord(original, planned)) {
        messageApiFail(MessageApiError.unavailable);
      }
      records.add(original ?? planned);
    }
    if (records.length == before.messages.length &&
        records.indexed.every(
          (item) => identical(item.$2, before.messages[item.$1]),
        )) {
      return before;
    }

    final links = <ChatTurnLink>[];
    for (final link in before.turnLinks) {
      final user = positions[link.userMessageId];
      final assistant = positions[link.assistantMessageId];
      if (user == null && assistant == null) continue;
      // 有用户楼的回合仍不能拆对；独立助手回合则只以助手楼为边界。
      if (assistant == null ||
          (link.userMessageId != null && (user == null || user >= assistant))) {
        messageApiFail(MessageApiError.unavailable);
      }
      links.add(link);
    }
    links.sort(
      (a, b) =>
          positions[a.firstMessageId]!.compareTo(positions[b.firstMessageId]!),
    );
    final opening = before.openingMessageId;
    final openingIndex = positions[opening];
    var last = openingIndex ?? -1;
    for (final link in links) {
      // The session's real reconciliation always visits the opening first,
      // followed by the projected pairs in order. Unlinked rows may interleave.
      if (positions[link.firstMessageId]! <= last) {
        messageApiFail(MessageApiError.unavailable);
      }
      last = positions[link.assistantMessageId]!;
    }
    return ChatMessageStream(
      messages: records,
      openingMessageId: openingIndex == null ? null : opening,
      openingVisibility: openingIndex == null
          ? ChatMessageVisibility.visible
          : before.openingVisibility,
      turnLinks: links,
      chatMetadata: before.chatMetadata,
      characterVariables: before.characterVariables,
    );
  }

  static bool _sameRecord(ChatMessageRecord a, ChatMessageRecord b) =>
      identical(a, b) ||
      (a.id == b.id &&
          a.role == b.role &&
          a.name == b.name &&
          a.hidden == b.hidden &&
          a.mes == b.mes &&
          a.createdAt.isAtSameMomentAs(b.createdAt) &&
          a.swipeId == b.swipeId &&
          _sameOpaque(a.swipes, b.swipes) &&
          _sameOpaque(a.candidateIds, b.candidateIds) &&
          _sameOpaque(a.variables, b.variables) &&
          _sameOpaque(a.swipeInfo, b.swipeInfo) &&
          _sameOpaque(a.extra, b.extra));

  // Input has already been frozen and bounded by the model. containsKey
  // distinguishes an explicit null from a missing member.
  static bool _sameOpaque(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map<String, Object?> && b is Map<String, Object?>) {
      return a.length == b.length &&
          a.entries.every(
            (entry) =>
                b.containsKey(entry.key) &&
                _sameOpaque(entry.value, b[entry.key]),
          );
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          a.indexed.every((entry) => _sameOpaque(entry.$2, b[entry.$1]));
    }
    return a.runtimeType == b.runtimeType && a == b;
  }
}
