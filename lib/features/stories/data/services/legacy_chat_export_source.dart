// 读取历史会话中的旧格式归档，供尚未保存插件来源的存档继续导出。
import 'dart:convert';

import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_session_snapshot.dart';
import 'st_chat_archive.dart';
import 'st_chat_stream_mapper.dart';

abstract final class LegacyChatExportSource {
  static Map<String, Object?>? header(ChatSessionSnapshot snapshot) {
    if (!snapshot.id.startsWith('session-st-')) return null;
    return StChatStreamMapper.archivedHeader(
      snapshot.id,
      snapshot.messageStream.chatMetadata,
    )?.fields;
  }

  static Map<String, Object?>? message(ChatMessageRecord message) {
    if (!message.id.startsWith('msg-import-')) return null;
    return StChatStreamMapper.archivedMessage(message)?.fields;
  }

  static Map<String, Object?> source(Map<String, Object?> fields) => {
    'format': 'sillyTavern',
    'json': jsonEncode(fields),
  };

  static Map<String, Object?> publicData(
    Map<String, Object?> value, {
    Map<String, Object?>? archived,
  }) => archived == null
      ? {...value}
      : {
          for (final entry in value.entries)
            if (entry.key != StChatArchive.key) entry.key: entry.value,
          if (archived.containsKey(StChatArchive.key))
            StChatArchive.key: archived[StChatArchive.key],
        };
}
