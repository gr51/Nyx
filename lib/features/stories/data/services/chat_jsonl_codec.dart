// 将真实会话导入导出接到 ST 保真编解码和权威消息流，保留独立的原始文档入口。
import 'dart:typed_data';

import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_session_snapshot.dart';
import '../models/st_chat_document.dart';
import 'st_chat_jsonl_codec.dart';
import 'st_chat_snapshot_adapter.dart';
import 'st_chat_stream_mapper.dart';
import 'st_chat_wire_value.dart';

abstract final class ChatJsonlCodec {
  static const maxBytes = StChatWireLimits.maxBytes;
  static const maxMessages = StChatWireLimits.maxMessages;
  static const maxLineBytes = StChatWireLimits.maxLineBytes;
  static const maxLines = StChatWireLimits.maxLines;
  static const maxDepth = StChatWireLimits.maxDepth;

  static StChatDocument decodeDocument(List<int> bytes) => StChatJsonlCodec.decode(bytes);

  /// Semantic JSON round trip, not original whitespace or numeric spelling.
  /// Duplicate JSON keys use the decoder's last value; unknown fields are inert.
  static Uint8List encodeDocument(StChatDocument document) => StChatJsonlCodec.encode(document);

  /// Every row becomes a record, including empty, hidden and system messages.
  /// The old UI projection never determines which archival data is retained.
  static ChatSessionSnapshot decode(List<int> bytes, {
    required CharacterCard character, required DateTime now,
  }) {
    final document = decodeDocument(bytes);
    final stream = StChatStreamMapper.decode(document,
      character: character, now: now);
    return StChatSnapshotAdapter.project(document, stream,
      character: character, now: now).snapshot;
  }

  /// Reads current stream order and stable record identity. External message_id
  /// fields stay opaque and never become Nyx persistent IDs. Imported names,
  /// dates and headers are unchanged unless corresponding state is edited.
  /// Internal archives are ID-bound; unproven or altered imported archives
  /// fail with unsupported. Public extra edits must use StChatMessageData.
  static Uint8List encode(ChatSessionSnapshot snapshot, {required String userName}) =>
      encodeDocument(StChatStreamMapper.encode(snapshot, userName: userName));
}
