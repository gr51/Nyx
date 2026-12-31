// 严格映射有界的列表侧车元数据，不读取或序列化会话正文。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/chat_history_organization.dart';
import 'chat_session_mapper.dart';

abstract final class ChatHistoryMapper {
  static const maxBytes = 2 * 1024 * 1024;
  static const maxEntries = 10000;
  static const maxRevision = 0x1fffffffffffff;

  static ChatHistoryOrganization decode(List<int> bytes) {
    if (bytes.length > maxBytes) throw const FormatException('History size');
    final document = jsonDecode(utf8.decode(bytes));
    if (document is! Map<String, dynamic> || document.length != 4 ||
        document['version'] != 1 || document['revision'] is! int ||
        (document['revision'] as int) < 1 ||
        (document['revision'] as int) > maxRevision) {
      throw const FormatException('History metadata');
    }
    return ChatHistoryOrganization(
      revision: document['revision'] as int,
      pinnedIds: _ids(document['pinnedIds']),
      archivedIds: _ids(document['archivedIds']),
    );
  }

  static Uint8List encode(ChatHistoryOrganization value) {
    if (value.revision < 1 || value.revision > maxRevision) {
      throw const FormatException('History revision');
    }
    final archived = value.archivedIds.toList()..sort();
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': 1,
      'revision': value.revision,
      'pinnedIds': _ids(value.pinnedIds),
      'archivedIds': _ids(archived),
    })));
    if (bytes.length > maxBytes) throw const FormatException('History size');
    return bytes;
  }

  static List<String> _ids(Object? value) {
    if (value is! List || value.length > maxEntries) {
      throw const FormatException('History IDs');
    }
    final ids = <String>[];
    final seen = <String>{};
    for (final id in value) {
      if (id is! String || !ChatSessionMapper.isSafeId(id) || !seen.add(id)) {
        throw const FormatException('History ID');
      }
      ids.add(id);
    }
    return ids;
  }
}
