// 验证附件元数据写入会话文档后能原样读回，且不带附件的旧文档仍按文本读取。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_image_attachment.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _id = 'session-synthetic-1';
final _media = {
  'type': 'image',
  'url': 'chat-media/${'a' * 64}.jpg',
  'mime_type': 'image/jpeg',
  'width': 1024,
  'height': 768,
  'bytes': 4096,
};

Map<String, dynamic> _document() =>
    jsonDecode(jsonEncode(ChatSessionMapper.encode(storageSnapshot())))
        as Map<String, dynamic>;

void main() {
  test('image-only user message round-trips through canonical messages', () {
    final document = _document();
    final messages = document['messages'] as List;
    final user = messages.cast<Map>().firstWhere((raw) => raw['role'] == 'user');
    user['mes'] = '';
    user['swipes'] = [''];
    user['extra'] = {
      'media': [_media],
    };
    final restored = ChatSessionMapper.decode(
      utf8.encode(jsonEncode(document)),
      fileId: _id,
    );
    final stream = restored.messageStream;
    final record = stream.messages.firstWhere((row) => row.role.value == 'user');
    expect(record.mes, isEmpty);
    final images = ChatImageAttachment.fromExtra(record.extra);
    expect(images, hasLength(1));
    expect(images.single.url, _media['url']);
    expect((images.single.width, images.single.height), (1024, 768));
    expect(stream.turnLinks.single.state.userText, isEmpty);
    expect(
      ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(restored),
        fileId: _id,
      ).messageStream.messages.where((row) => row.extra.isNotEmpty),
      hasLength(1),
    );
  });

  test('documents without media keep text-only reading and strict invalid input', () {
    final restored = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(storageSnapshot()),
      fileId: _id,
    );
    final record = restored.messageStream.messages
        .firstWhere((row) => row.role.value == 'user');
    expect(record.mes, '合成问题');
    expect(ChatImageAttachment.fromExtra(record.extra), isEmpty);

    final broken = _document();
    final user = (broken['messages'] as List).cast<Map>().firstWhere(
      (raw) => raw['role'] == 'user',
    );
    user['extra'] = {
      'media': [
        {..._media, 'url': '../escape.jpg'},
      ],
    };
    final decoded = ChatSessionMapper.decode(
      utf8.encode(jsonEncode(broken)),
      fileId: _id,
    );
    expect(
      ChatImageAttachment.fromExtra(
        decoded.messageStream.messages
            .firstWhere((row) => row.role.value == 'user')
            .extra,
      ),
      isEmpty,
    );
  });
}
