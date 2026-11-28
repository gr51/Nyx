// 验证 JSONL 经持久化和会话备份恢复后的候选变量、规则状态、隐藏楼层与未知字段保真。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/session_backup_participant.dart';
import 'package:nyx/features/stories/data/services/st_chat_message_data.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

List<int> _jsonl(List<Map<String, Object?>> rows) => utf8.encode(rows.map(jsonEncode).join('\n'));
List<Map<String, Object?>> _rows(ChatSessionSnapshot snapshot) => utf8.decode(
  ChatJsonlCodec.encode(snapshot, userName: 'export-user'),
).trim().split('\n').map((line) => jsonDecode(line) as Map<String, Object?>).toList();
ChatSessionSnapshot _persist(ChatSessionSnapshot snapshot) => ChatSessionMapper.decode(
  ChatSessionMapper.encodeBytes(snapshot), fileId: snapshot.id, recoverInterrupted: false,
);

List<Map<String, Object?>> _source({int count = 3, int selected = 1}) => [
  {'chat_metadata': {'variables': {'level': 5}, 'extension': [null, {'opaque': true}]},
    'unknown_header': {'keep': [1, false, null]}},
  {'mes': '隐藏提问', 'is_user': true, 'is_hidden': true, 'unknown': 'user'},
  {'mes': '相同答复', 'is_user': false, 'is_system': false, 'is_hidden': true,
    'swipes': List.filled(count, '相同答复'), 'swipe_id': selected,
    'variables': [for (var index = 0; index < count; index++) {'slot': index, 'stats': {'hp': index + 10}}],
    'swipe_info': [for (var index = 0; index < count; index++) {
      'variables': {'slot': index}, 'rules': {'applied': ['rule-$index']},
      'extra': {'extension': [index, null]},
    }],
    'unknown_message': {'version': 100, 'keep': true}},
  {'mes': '', 'is_hidden': true, 'extra': null, 'unknown_empty_floor': [null]},
];

void main() {
  for (final (count, selected) in [(3, 1), (24, 23)]) {
    test('$count swipes retain positional data across selection, persistence and JSONL reimport', () {
      final rows = _source(count: count, selected: selected);
      final snapshot = ChatJsonlCodec.decode(_jsonl(rows), character: storageCharacter(), now: DateTime.utc(2026));
      final restored = _persist(snapshot);
      expect(_rows(restored), rows);
      expect(restored.messageStream.messages.map((m) => m.hidden), everyElement(isTrue));
      final assistant = restored.messageStream.messages[1];
      final window = StChatMessageData.read(assistant).window!;
      for (final index in [0, assistant.swipes.length - 1]) {
        final selectedMessage = assistant.selectSwipe(index)!;
        final sourceIndex = window.sourceIndex(index)!;
        expect(selectedMessage.selectedVariables['slot'], sourceIndex);
        expect(StChatMessageData.read(selectedMessage).extra['rules'], {'applied': ['rule-$sourceIndex']});
        final edited = StChatMessageData.replaceSelectedSwipeInfo(selectedMessage, {
          ...selectedMessage.selectedInfo, 'rules': {'applied': ['edited-$sourceIndex']},
        });
        final stream = restored.messageStream.copyWith(messages: [
          restored.messageStream.messages[0], edited, restored.messageStream.messages[2],
        ]);
        final output = _rows(_persist(restored.copyWith(messageStream: stream)));
        final expected = jsonDecode(jsonEncode(rows)) as List;
        (expected[2] as Map)['swipe_id'] = sourceIndex;
        ((expected[2] as Map)['swipe_info'] as List)[sourceIndex]['rules'] = {'applied': ['edited-$sourceIndex']};
        expect(output, expected);
        final reimported = ChatJsonlCodec.decode(_jsonl(output), character: storageCharacter(), now: DateTime.utc(2026));
        expect(_rows(_persist(reimported)), output);
      }
    });
  }

  test('v16 migration retains each reply state while native JSONL remaps complete candidates', () {
    final source = storageSnapshot(turns: [ChatTurn.withReplies(
      id: 'turn-legacy', userText: 'question', selectedReply: 2,
      assistantVisibility: ChatMessageVisibility.hidden,
      replies: const [
        ChatReply(text: 'same', status: ChatTurnStatus.complete, sampling: SamplingParameters(maxTokens: 101)),
        ChatReply(text: 'partial', status: ChatTurnStatus.stopped),
        ChatReply(text: 'same', status: ChatTurnStatus.complete, sampling: SamplingParameters(maxTokens: 303)),
      ],
    )]);
    final migrated = ChatSessionMapper.decode(utf8.encode(jsonEncode(v16SessionDocument(source))),
      fileId: source.id, recoverInterrupted: false);
    final persisted = _persist(migrated);
    expect(persisted.turns.single.replies.map((r) => r.sampling?.maxTokens), [101, null, 303]);
    expect(persisted.turns.single.selectedReply, 2);
    final assistant = persisted.messageStream.messages.last;
    final withData = ChatMessageRecord(id: assistant.id, role: assistant.role,
      name: assistant.name, hidden: assistant.hidden, mes: assistant.mes,
      createdAt: assistant.createdAt, swipes: assistant.swipes, swipeId: assistant.swipeId,
      variables: [for (var i = 0; i < 3; i++) {'slot': i}],
      swipeInfo: [for (var i = 0; i < 3; i++) {...assistant.swipeInfo[i], 'rules': {'slot': i}}],
      extra: assistant.extra);
    final output = _rows(_persist(persisted.copyWith(messageStream: persisted.messageStream.copyWith(
      messages: [...persisted.messageStream.messages.take(2), withData],
    )))).last;
    expect(output['swipes'], ['same', 'same']);
    expect(output['swipe_id'], 1);
    expect(output['is_system'], isTrue);
    expect(output['variables'], [{'slot': 0}, {'slot': 2}]);
    final info = output['swipe_info'] as List;
    expect(info.map((entry) => entry['rules']), [{'slot': 0}, {'slot': 2}]);
    expect(info.map((entry) => entry['sampling']['maxTokens']), [101, 303]);
    final reimported = ChatJsonlCodec.decode(_jsonl([{'chat_metadata': {}}, output]),
      character: storageCharacter(), now: DateTime.utc(2026));
    expect(reimported.messageStream.messages.single.selectedVariables, {'slot': 2});
  });

  test('backup publish and rollback preserve imported bytes, sidecars and every opaque slot', () async {
    final root = await Directory.systemTemp.createTemp('nyx-g15-session-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final stage = await Directory('${root.path}/stage').create();
      final rows = _source();
      final snapshot = ChatJsonlCodec.decode(_jsonl(rows), character: storageCharacter(), now: DateTime.utc(2026));
      final bytes = ChatSessionMapper.encodeBytes(snapshot);
      final live = File('${docs.path}/chat-sessions-v1/${snapshot.id}.json');
      await live.parent.create();
      await live.writeAsBytes(bytes);
      final participant = SessionBackupParticipant(docs);
      await participant.collect(stage);
      await participant.validate(stage);
      final currentBytes = ChatSessionMapper.encodeBytes(snapshot.copyWith(draft: 'local changes'));
      await live.writeAsBytes(currentBytes);
      final sidecar = File('${docs.path}/nyx-chat-bookmarks-v1-session-local.json');
      await sidecar.writeAsString('local sidecar');
      final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
      expect(await live.readAsBytes(), bytes);
      expect(await sidecar.exists(), isFalse);
      expect(_rows(ChatSessionMapper.decode(await live.readAsBytes(), fileId: snapshot.id)), rows);
      await commit.rollback();
      expect(await live.readAsBytes(), currentBytes);
      expect(await sidecar.readAsString(), 'local sidecar');
      // Invalid staged data must not publish or disturb the live session.
      final damagedStage = await Directory('${root.path}/damaged/chat-sessions-v1').create(recursive: true);
      await File('${damagedStage.path}/${snapshot.id}.json').writeAsString('{synthetic-private');
      await expectLater(
        participant.publish(damagedStage.parent, Directory('${root.path}/bad-rollback')),
        throwsA(isA<FormatException>()
          .having((error) => error.toString(), 'redacted', isNot(contains('synthetic-private')))),
      );
      expect(await live.readAsBytes(), currentBytes);
      expect(await sidecar.readAsString(), 'local sidecar');
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('bad and oversized physical JSONL rows reject atomically with redacted line numbers', () {
    for (final (tail, issue) in [
      ('{"mes":"synthetic-private",bad}', ChatTransferIssue.malformed),
      ('{"mes":"${'x' * ChatJsonlCodec.maxLineBytes}"}', ChatTransferIssue.tooLarge),
    ]) {
      final bytes = utf8.encode('{"chat_metadata":{}}\n{"mes":"valid"}\n\n$tail');
      expect(() => ChatJsonlCodec.decode(bytes, character: storageCharacter(), now: DateTime.utc(2026)),
        throwsA(isA<ChatTransferFailure>()
          .having((e) => e.issue, 'issue', issue)
          .having((e) => e.lineNumber, 'line', 4)
          .having((e) => e.toString(), 'redacted', isNot(contains('synthetic-private')))));
    }
  });
}
