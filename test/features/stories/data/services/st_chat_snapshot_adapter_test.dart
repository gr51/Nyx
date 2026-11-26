// 覆盖保真消息流与旧 UI 投影的分离，保证不配对、不显示的消息仍可完整导出。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/st_chat_snapshot_adapter.dart';
import 'package:nyx/features/stories/data/services/st_chat_stream_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';

import '../../../../support/chat_session_storage_fixture.dart';

StChatDocument _document(List<Map<String, Object?>> messages) => StChatDocument(
  header: StChatHeader.fromJson({'chat_metadata': {'synthetic': true}}),
  messages: messages.map((row) => StChatMessage.fromJson(row)).toList(),
);

StChatSnapshotProjection _project(StChatDocument document) {
  final now = DateTime.utc(2026);
  return StChatSnapshotAdapter.project(document,
    StChatStreamMapper.decode(document, character: storageCharacter(), now: now),
    character: storageCharacter(), now: now);
}

void main() {
  test('only real adjacent pairs and first greeting are projected into old UI', () {
    final document = _document([
      {'mes': '合成开场', 'is_system': true},
      {'mes': '独立回复'},
      {'mes': '问题甲', 'is_user': true},
      {'mes': '问题乙', 'is_user': true},
      {'mes': '回答乙', 'is_hidden': true},
      {'mes': '又一回答'},
      {'mes': '末尾问题', 'is_user': true},
    ]);
    final projection = _project(document);
    expect(projection.document, same(document));
    expect(projection.snapshot.opening, '合成开场');
    expect(projection.snapshot.openingVisibility, ChatMessageVisibility.hidden);
    expect(projection.snapshot.turns, hasLength(1));
    expect(projection.snapshot.turns.single.userText, '问题乙');
    expect(projection.snapshot.turns.single.assistantVisibility, ChatMessageVisibility.hidden);
    expect(projection.omittedMessageIndices, [1, 2, 5, 6]);
    expect(projection.snapshot.messageStream.messages, hasLength(7));
    expect(() => projection.omittedMessageIndices.clear(), throwsUnsupportedError);
  });

  test('narrator empty and comment rows survive with no synthetic pair sides', () {
    final document = _document([
      {'mes': '旁白', 'extra': {'type': 'narrator'}},
      {'mes': '', 'is_system': true},
      {'mes': '旁注', 'extra': {'type': 'comment'}, 'is_system': true},
      {'mes': '问题', 'is_user': true},
      {'mes': '回答', 'swipes': ['旧回答', '回答'], 'swipe_id': 1},
    ]);
    final projection = _project(document);
    expect(projection.omittedMessageIndices, [0, 1, 2]);
    final messages = projection.snapshot.messageStream.messages;
    expect(messages.map((message) => message.mes), ['旁白', '', '旁注', '问题', '回答']);
    expect(messages[0].role, ChatMessageRole.system);
    expect(messages[2].role, ChatMessageRole.system);
    expect(messages.last.swipes, ['旧回答', '回答']);
    final exported = ChatJsonlCodec.decodeDocument(
      ChatJsonlCodec.encode(projection.snapshot, userName: '合成用户'));
    expect(exported.messages.map((message) => message.fields),
      document.messages.map((message) => message.fields));
  });

  test('a system row between user and assistant prevents fabricated adjacency', () {
    final projection = _project(_document([
      {'mes': 'question', 'is_user': true},
      {'mes': 'narrator', 'extra': {'type': 'narrator'}},
      {'mes': 'answer'},
    ]));
    expect(projection.snapshot.turns, isEmpty);
    expect(projection.omittedMessageIndices, [0, 1, 2]);
    expect(projection.snapshot.messageStream.messages, hasLength(3));
  });

  test('large greeting and more than 1024 unpaired users remain in the stream', () {
    final long = 'x' * (ChatMessageLimits.opening + 1);
    final projection = _project(_document([
      {'mes': long},
      for (var index = 0; index <= ChatMessageStream.maxTurns; index++)
        {'mes': '合成问题-$index', 'is_user': true},
    ]));
    expect(projection.snapshot.opening, isEmpty);
    expect(projection.snapshot.turns, isEmpty);
    expect(projection.snapshot.messageStream.messages.first.mes, long);
    expect(projection.snapshot.messageStream.messages, hasLength(ChatMessageStream.maxTurns + 2));
  });
}
