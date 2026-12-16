// 编码原生聊天交换文件，并为注册导出器提供冻结会话及可选来源归档。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_import_source.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/chat_turn.dart';
import 'legacy_chat_export_source.dart';

abstract final class ChatExportDocument {
  static const nativeFormat = 'nyx-chat';
  static const maxNativeBytes = 8 * 1024 * 1024;

  static List<int> encode(
    ({ChatSessionSnapshot snapshot, String userName}) input,
  ) => _encode(input);

  static Uint8List encodeNative(
    ({ChatSessionSnapshot snapshot, String userName}) input,
  ) => _encode(input, native: true);

  static Uint8List _encode(
    ({ChatSessionSnapshot snapshot, String userName}) input, {
    bool native = false,
  }) {
    final (:snapshot, :userName) = input;
    final stream = snapshot.messageStream;
    final turns = {for (final turn in snapshot.turns) turn.id: turn};
    final assistantTurns = {
      for (final link in stream.turnLinks)
        link.assistantMessageId: turns[link.state.id] ?? link.state,
    };
    final deleted = {
      if (stream.openingVisibility == ChatMessageVisibility.deleted)
        stream.openingMessageId,
      for (final link in stream.turnLinks) ...[
        if (link.state.userVisibility == ChatMessageVisibility.deleted)
          link.userMessageId,
        if (link.state.assistantVisibility == ChatMessageVisibility.deleted)
          link.assistantMessageId,
      ],
    };
    final legacySource = LegacyChatExportSource.header(snapshot);
    final source = native ? null : legacySource;
    final metadata =
        source?['chat_metadata'] ??
        ChatImportSource.publicData(stream.chatMetadata);
    final output = _ConversationBytes(
      maxBytes: native ? maxNativeBytes : 16 * 1024 * 1024,
    );
    final encoder = JsonUtf8Encoder().startChunkedConversion(output);
    encoder.add({
      if (native) 'format': nativeFormat,
      'version': 1,
      'userName': userName,
      'characterName':
          stream.opening?.name ??
          stream.messages
              .where((message) => message.role == ChatMessageRole.assistant)
              .firstOrNull
              ?.name ??
          snapshot.character.name,
      'createdAt': snapshot.createdAt.toUtc().toIso8601String(),
      'metadata': native
          ? LegacyChatExportSource.publicData(
              ChatImportSource.publicData(stream.chatMetadata),
              archived: legacySource?['chat_metadata'] as Map<String, Object?>?,
            )
          : metadata,
      if (!native) ...{
        'metadataJson': jsonEncode(metadata),
        'provenance': ?ChatImportSource.read(stream.chatMetadata),
      },
      'characterVariables': stream.characterVariables,
      'openingVisibility': deleted.contains(stream.openingMessageId)
          ? ChatMessageVisibility.visible.name
          : stream.openingVisibility.name,
      'turnLinks': [
        for (final link in stream.turnLinks)
          if (!deleted.contains(link.assistantMessageId))
            {
              'userMessageId': deleted.contains(link.userMessageId)
                  ? null
                  : link.userMessageId,
              'assistantMessageId': link.assistantMessageId,
              'userVisibility': link.state.userVisibility.name,
              'assistantVisibility': link.state.assistantVisibility.name,
            },
      ],
      if (source != null) 'source': LegacyChatExportSource.source(source),
      'messages': [
        for (final message in stream.messages)
          if (!deleted.contains(message.id))
            _record(
              message,
              assistantTurns[message.id],
              native: native,
              isOpening: message.id == stream.openingMessageId,
            ),
      ],
    });
    encoder.close();
    return output.bytes.takeBytes();
  }

  static Map<String, Object?> _record(
    ChatMessageRecord message,
    ChatTurn? turn, {
    required bool native,
    required bool isOpening,
  }) {
    final legacySource = LegacyChatExportSource.message(message);
    final source = native ? null : legacySource;
    final extra = source == null
        ? ChatImportSource.publicData(message.extra)
        : source['extra'];
    final replies = {
      if (turn != null)
        for (final (index, reply) in turn.replies.indexed)
          turn.assistantCandidateIds[index]: reply,
    };
    return {
      'id': message.id,
      'name': message.name,
      'role': message.role.value,
      'hidden': message.hidden,
      'text': message.mes,
      'createdAt': message.createdAt.toUtc().toIso8601String(),
      'swipes': message.swipes,
      'candidateIds': message.candidateIds,
      'isOpening': isOpening,
      'swipeId': message.swipeId,
      if (!native) 'swipeIndex': message.swipeId,
      if (replies.isNotEmpty) ...{
        'candidateStatus': [
          for (final id in message.candidateIds) replies[id]?.status.name,
        ],
        'candidateFailure': [
          for (final id in message.candidateIds) replies[id]?.failure?.name,
        ],
      },
      'variables': message.variables,
      'swipeInfo': message.swipeInfo,
      'extra': native
          ? legacySource == null
                ? ChatImportSource.publicData(message.extra)
                : legacySource['extra'] ?? const <String, Object?>{}
          : extra,
      if (!native) ...{
        'dataJson': jsonEncode({
          'variables': message.variables,
          'swipeInfo': message.swipeInfo,
          'extra': extra,
        }),
        'provenance': ?ChatImportSource.read(message.extra),
      },
      if (source != null) 'source': LegacyChatExportSource.source(source),
    };
  }
}

final class _ConversationBytes implements Sink<List<int>> {
  _ConversationBytes({required this.maxBytes});

  final int maxBytes;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > maxBytes) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
