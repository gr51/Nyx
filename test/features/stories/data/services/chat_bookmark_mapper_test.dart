// 验证书签只持久化稳定身份，不复制正文且拒绝跨会话和重复目标。
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_bookmark_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_bookmark.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';

void main() {
  const target = ChatBookmark(sessionId: 'session-edit', part: ChatMessagePart.assistant, turnId: 'turn-edit');
  test('round trip carries identity only', () {
    final bytes = ChatBookmarkMapper.encode('session-edit', [target]);
    expect(ChatBookmarkMapper.decode(bytes, 'session-edit'), [target]);
    final row = ((jsonDecode(utf8.decode(bytes)) as Map)['bookmarks'] as List).single as Map;
    expect(row.keys.toSet(), {'part', 'turnId'});
    expect(() => ChatBookmarkMapper.decode(bytes, 'other'), throwsFormatException);
    expect(() => ChatBookmarkMapper.encode('session-edit', [target, target]), throwsFormatException);
  });
  test('unknown fields and invalid target fail closed', () {
    final document = jsonDecode(utf8.decode(ChatBookmarkMapper.encode('session-edit', [target]))) as Map;
    (document['bookmarks'] as List).first['oldBody'] = 'do not recover';
    expect(() => ChatBookmarkMapper.decode(Uint8List.fromList(utf8.encode(jsonEncode(document))), 'session-edit'),
      throwsFormatException);
  });
}
