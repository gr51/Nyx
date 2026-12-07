// 将 ST 消息流接入会话快照，只为旧界面建立真实相邻消息的投影关系。
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';
import '../models/st_chat_document.dart';
import 'st_chat_archive.dart';

final class StChatSnapshotProjection {
  StChatSnapshotProjection({
    required this.document,
    required this.snapshot,
    required List<int> omittedMessageIndices,
  }) : omittedMessageIndices = List<int>.unmodifiable(omittedMessageIndices);

  final StChatDocument document;
  final ChatSessionSnapshot snapshot;

  /// Zero-based indices not displayed by the legacy opening/pair UI. Every
  /// message still lives in snapshot.messageStream and participates in export.
  final List<int> omittedMessageIndices;

  @override
  String toString() => 'StChatSnapshotProjection(<redacted>)';
}

abstract final class StChatSnapshotAdapter {
  static StChatSnapshotProjection project(
    StChatDocument document,
    ChatMessageStream source, {
    required CharacterCard character,
    required DateTime now,
  }) {
    final projection = projectStream(
      source,
      id: StChatArchive.sessionId(
        StChatArchive.payload(document.header.fields),
      ),
      character: character,
      now: now,
    );
    return StChatSnapshotProjection(
      document: document,
      snapshot: projection.snapshot,
      omittedMessageIndices: projection.omittedMessageIndices,
    );
  }

  static ({ChatSessionSnapshot snapshot, List<int> omittedMessageIndices})
  projectStream(
    ChatMessageStream source, {
    required String id,
    required CharacterCard character,
    required DateTime now,
  }) {
    final messages = source.messages;
    final projected = <int>{};
    final links = <ChatTurnLink>[];
    String? openingId;
    var openingVisibility = ChatMessageVisibility.visible;
    ChatMessageVisibility visibility(ChatMessageRecord message) =>
        message.hidden
        ? ChatMessageVisibility.hidden
        : ChatMessageVisibility.visible;

    if (messages.isNotEmpty &&
        messages.first.role == ChatMessageRole.assistant &&
        messages.first.mes.trim().isNotEmpty &&
        messages.first.mes.length <= ChatMessageLimits.opening) {
      openingId = messages.first.id;
      openingVisibility = visibility(messages.first);
      projected.add(0);
    }
    for (var index = 0; index + 1 < messages.length; index++) {
      final user = messages[index];
      final assistant = messages[index + 1];
      if (user.role != ChatMessageRole.user ||
          assistant.role != ChatMessageRole.assistant ||
          user.mes.trim().isEmpty ||
          assistant.mes.trim().isEmpty) {
        continue;
      }
      links.add(
        ChatTurnLink(
          state: ChatTurn.withReplies(
            id: 'turn-import-${newOpaqueId()}',
            userText: user.mes,
            userVisibility: visibility(user),
            assistantVisibility: visibility(assistant),
            // v17 links carry compatibility state only. Candidate bodies and
            // selected candidate data are authoritative on ChatMessageRecord.
            replies: [
              ChatReply(text: assistant.mes, status: ChatTurnStatus.complete),
            ],
          ),
          userMessageId: user.id,
          assistantMessageId: assistant.id,
        ),
      );
      projected.addAll([index, index + 1]);
      index++;
    }
    final stream = ChatMessageStream(
      messages: messages,
      openingMessageId: openingId,
      openingVisibility: openingVisibility,
      turnLinks: links,
      chatMetadata: source.chatMetadata,
      characterVariables: source.characterVariables,
    );
    return (
      snapshot: ChatSessionSnapshot(
        id: id,
        character: character,
        opening: '',
        turns: const [],
        messageStream: stream,
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
        revision: 1,
      ),
      omittedMessageIndices: [
        for (var index = 0; index < messages.length; index++)
          if (!projected.contains(index)) index,
      ],
    );
  }
}
