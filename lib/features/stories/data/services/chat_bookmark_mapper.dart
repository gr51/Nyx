// 严格映射独立命名空间的有界书签文档，拒绝损坏或未知结构。
import 'dart:convert';
import 'dart:typed_data';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/models/chat_message_part.dart';
import 'chat_session_mapper.dart';

abstract final class ChatBookmarkMapper {
  static const maxBytes = 512 * 1024;
  static const maxBookmarks = 2049;
  static const namespace = 'nyx.chat-message-bookmarks';
  static const _filePrefix = 'nyx-chat-bookmarks-v1-';
  static final _turnId = RegExp(r'^turn-[a-z0-9-]{1,128}$');

  static String fileName(String sessionId) {
    if (!ChatSessionMapper.isSafeId(sessionId)) {
      throw const FormatException('Invalid session');
    }
    return '$_filePrefix$sessionId.json';
  }

  static String? sessionIdFromFileName(String name) {
    if (!name.startsWith(_filePrefix) || !name.endsWith('.json')) {
      return null;
    }
    final id = name.substring(_filePrefix.length, name.length - 5);
    return ChatSessionMapper.isSafeId(id) ? id : null;
  }

  static void check(ChatBookmark bookmark) {
    if (!ChatSessionMapper.isSafeId(bookmark.sessionId) ||
        (bookmark.part == ChatMessagePart.opening ? bookmark.turnId != null
            : bookmark.turnId == null || _turnId.stringMatch(bookmark.turnId!) != bookmark.turnId)) {
      throw const FormatException('Invalid bookmark target');
    }
  }

  static List<ChatBookmark> decode(Uint8List? bytes, String sessionId) {
    if (!ChatSessionMapper.isSafeId(sessionId)) throw const FormatException('Invalid session');
    if (bytes == null) return const [];
    if (bytes.length > maxBytes) throw const FormatException('Too large');
    final document = jsonDecode(utf8.decode(bytes));
    if (document is! Map<String, dynamic> || document.length != 4 ||
        document['namespace'] != namespace || document['version'] != 1 ||
        document['sessionId'] != sessionId || document['bookmarks'] is! List) {
      throw const FormatException('Invalid bookmark document');
    }
    final rows = document['bookmarks'] as List;
    if (rows.length > maxBookmarks) throw const FormatException('Too many');
    final result = <ChatBookmark>[];
    final unique = <ChatBookmark>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic> || row.length != 2 ||
          !row.containsKey('part') || !row.containsKey('turnId') || row['part'] is! String ||
          (row['turnId'] != null && row['turnId'] is! String)) {
        throw const FormatException('Invalid bookmark');
      }
      final bookmark = ChatBookmark(sessionId: sessionId,
        part: ChatMessagePart.values.byName(row['part'] as String), turnId: row['turnId'] as String?);
      check(bookmark);
      if (!unique.add(bookmark)) throw const FormatException('Duplicate bookmark');
      result.add(bookmark);
    }
    return List.unmodifiable(result);
  }

  static Uint8List encode(String sessionId, List<ChatBookmark> bookmarks) {
    if (!ChatSessionMapper.isSafeId(sessionId) || bookmarks.length > maxBookmarks) {
      throw const FormatException('Invalid bookmarks');
    }
    final unique = <ChatBookmark>{};
    for (final bookmark in bookmarks) {
      check(bookmark);
      if (bookmark.sessionId != sessionId || !unique.add(bookmark)) {
        throw const FormatException('Invalid bookmark session or duplicate');
      }
    }
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'namespace': namespace, 'version': 1, 'sessionId': sessionId,
      'bookmarks': [for (final bookmark in bookmarks) {'part': bookmark.part.name, 'turnId': bookmark.turnId}],
    })));
    if (bytes.length > maxBytes) throw const FormatException('Too large');
    return bytes;
  }
}
