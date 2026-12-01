// 覆盖真实 JSONL 入口的消息流保真、编辑导出、候选窗口、边界与 v16 替代回复回归。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/st_chat_archive.dart';
import 'package:nyx/features/stories/data/services/st_chat_message_data.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_opaque_data.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

List<int> _bytes(List<Map<String, Object?>> rows, {
  Map<String, Object?> header = const {'chat_metadata': <String, Object?>{}},
}) => utf8.encode([header, ...rows].map(jsonEncode).join('\n'));

ChatSessionSnapshot _decode(List<Map<String, Object?>> rows, {
  Map<String, Object?> header = const {'chat_metadata': <String, Object?>{}},
}) => ChatJsonlCodec.decode(_bytes(rows, header: header),
  character: storageCharacter(), now: DateTime.utc(2026));

List<Map<String, Object?>> _rows(ChatSessionSnapshot snapshot) =>
    utf8.decode(ChatJsonlCodec.encode(snapshot, userName: '合成导出用户'))
        .trim().split('\n').map((line) => jsonDecode(line) as Map<String, Object?>).toList();

ChatSessionSnapshot _records(ChatSessionSnapshot snapshot,
    List<ChatMessageRecord> messages, {Map<String, Object?>? metadata}) =>
    snapshot.copyWith(messageStream: ChatMessageStream(messages: messages,
      chatMetadata: metadata ?? snapshot.messageStream.chatMetadata,
      characterVariables: snapshot.messageStream.characterVariables));

ChatMessageRecord _change(ChatMessageRecord message, {
  String? name, bool? hidden, List<Map<String, Object?>>? variables,
  List<Map<String, Object?>>? info, Map<String, Object?>? extra, DateTime? date,
}) => ChatMessageRecord(id: message.id, role: message.role,
  name: name ?? message.name, hidden: hidden ?? message.hidden,
  mes: message.mes, createdAt: date ?? message.createdAt,
  swipes: message.swipes, swipeId: message.swipeId,
  variables: variables ?? message.variables, swipeInfo: info ?? message.swipeInfo,
  extra: extra ?? message.extra);

void main() {
  test('absent null empty and populated extra retain their wire state', () {
    final rows = <Map<String, Object?>>[
      {'mes': 'synthetic'},
      {'mes': 'synthetic', 'extra': null},
      {'mes': 'synthetic', 'extra': <String, Object?>{}},
      {'mes': 'synthetic', 'extra': {'nested': [null, {}, {'keep': true}]}},
    ];
    for (final (index, row) in rows.indexed) {
      final snapshot = _decode([row]);
      expect(_rows(snapshot).last, row, reason: 'extra input index $index');
      final message = snapshot.messageStream.messages.single;
      for (final value in <Map<String, Object?>>[{}, {'edited': true}]) {
        final edited = StChatMessageData.replaceEnvelopeExtra(message, value);
        expect(_rows(_records(snapshot, [edited])).last, {...row, 'extra': value},
          reason: 'extra edit input index $index');
      }
      final nulled = StChatMessageData.clearEnvelopeExtra(message, removeKey: false);
      expect(_rows(_records(snapshot, [nulled])).last, {...row, 'extra': null});
      final removed = StChatMessageData.clearEnvelopeExtra(message, removeKey: true);
      expect(_rows(_records(snapshot, [removed])).last, {'mes': 'synthetic'});
      final restored = StChatMessageData.replaceEnvelopeExtra(removed, {});
      expect(_rows(_records(snapshot, [restored])).last, {'mes': 'synthetic', 'extra': {}});
    }
  });

  test('nullable user flags remain distinct through the live entry', () {
    final rows = <Map<String, Object?>>[
      {'mes': 'synthetic'}, {'mes': 'synthetic', 'is_user': null},
      {'mes': 'synthetic', 'is_user': false},
    ];
    expect(_rows(_decode(rows)).skip(1), rows);
  });

  test('public selected extra edits preserve envelope unknown fields and raw slots', () {
    final row = <String, Object?>{
      'mes': 'same', 'swipes': ['same', 'same'], 'swipe_id': 1,
      'extra': {'envelope': true}, 'unknown': {'keep': null},
      'swipe_info': [null, {'type': 'narrator', 'selected': true}],
    };
    final snapshot = _decode([row]);
    final message = snapshot.messageStream.messages.single;
    final edited = StChatMessageData.replaceExtra(message, {});
    expect(StChatMessageData.read(edited).extra, isEmpty);
    expect(_rows(_records(snapshot, [edited])).last, {
      ...row, 'swipe_info': [null, {}],
    });
    final nulled = StChatMessageData.replaceSelectedSwipeInfo(message, null);
    expect(StChatMessageData.read(nulled).extra, {'envelope': true});
    expect(_rows(_records(snapshot, [nulled])).last, {...row, 'swipe_info': [null, null]});
    final removed = StChatMessageData.replaceSelectedSwipeInfo(message, null, remove: true);
    expect(_rows(_records(snapshot, [removed])).last, {...row, 'swipe_info': [null]});
    final restored = StChatMessageData.replaceSelectedSwipeInfo(removed, {});
    expect(_rows(_records(snapshot, [restored])).last, {...row, 'swipe_info': [null, {}]});
  });

  test('explicit empty swipe info can be introduced over missing and null slots', () {
    for (final fields in <Map<String, Object?>>[
      {}, {'swipe_info': null}, {'swipe_info': []}, {'swipe_info': [null]},
    ]) {
      final row = <String, Object?>{'mes': 'synthetic', ...fields,
        'extra': {'type': 'narrator'}};
      final snapshot = _decode([row]);
      final message = snapshot.messageStream.messages.single;
      final edited = StChatMessageData.replaceSelectedSwipeInfo(message, {});
      expect(StChatMessageData.read(edited).extra, isEmpty);
      expect(_rows(_records(snapshot, [edited])).last, {...row, 'swipe_info': [{}]});
      expect(_rows(snapshot).last, row);
    }
  });

  test('selected swipe type controls role while wire fields remain unchanged', () {
    final rows = <Map<String, Object?>>[
      {'mes': 'narrator', 'swipe_info': [{'type': 'narrator'}]},
      {'mes': 'comment', 'swipe_info': [{'type': 'comment'}], 'extra': {}},
      {'mes': 'assistant', 'swipe_info': [{}], 'extra': {'type': 'narrator'}},
      {'mes': 'narrator', 'swipe_info': [null], 'extra': {'type': 'narrator'}},
      {'mes': 'comment', 'swipe_info': null, 'extra': {'type': 'comment'}},
      {'mes': 'narrator', 'swipe_info': [], 'extra': {'type': 'narrator'}},
      {'mes': 'narrator', 'extra': {'type': 'narrator'}},
      {'mes': 'user', 'is_user': true, 'swipe_info': [{'type': 'narrator'}]},
    ];
    final snapshot = _decode(rows);
    expect(snapshot.messageStream.messages.map((message) => message.role), [
      ChatMessageRole.system, ChatMessageRole.system, ChatMessageRole.assistant,
      ChatMessageRole.system, ChatMessageRole.system, ChatMessageRole.system,
      ChatMessageRole.system, ChatMessageRole.user,
    ]);
    expect(snapshot.opening, isEmpty);
    expect(snapshot.turns, isEmpty);
    expect(_rows(snapshot).skip(1), rows);
  });

  test('switching differently typed swipes projects current role without rewriting flags', () {
    final row = <String, Object?>{'mes': 'same', 'swipes': ['same', 'same', 'same'],
      'swipe_id': 0, 'swipe_info': [{'type': 'narrator'}, {}, {'type': 'comment'}]};
    final snapshot = _decode([row]);
    final message = snapshot.messageStream.messages.single;
    for (var index = 0; index < 3; index++) {
      final selected = message.selectSwipe(index)!;
      expect(StChatMessageData.read(selected).role,
        index == 1 ? ChatMessageRole.assistant : ChatMessageRole.system);
      final output = _rows(_records(snapshot, [selected])).last;
      expect(output, {...row, 'swipe_id': index});
      expect(_decode([output]).messageStream.messages.single.role,
        index == 1 ? ChatMessageRole.assistant : ChatMessageRole.system);
    }
  });

  test('unbound replaced and missing imported archives fail without dropping unknown data', () {
    final snapshot = _decode([{'mes': 'synthetic', 'unknown': 'synthetic-private'}]);
    final message = snapshot.messageStream.messages.single;
    final other = _decode([{'mes': 'other'}]).messageStream.messages.single;
    final archive = message.extra[StChatArchive.key]! as Map<String, Object?>;
    final invalid = <Map<String, Object?>>[
      {},
      {StChatArchive.key: null},
      {StChatArchive.key: other.extra[StChatArchive.key]},
      {StChatArchive.key: {...archive, 'fields': {'mes': 'forged'}}},
      {StChatArchive.key: {...archive, 'version': 1}},
    ];
    for (final (index, extra) in invalid.indexed) {
      final edited = _change(message, extra: extra);
      expect(() => _rows(_records(snapshot, [edited])), throwsA(
        isA<ChatTransferFailure>().having((failure) => failure.issue, 'issue',
          ChatTransferIssue.unsupported).having((failure) => failure.toString(),
            'redacted', isNot(contains('synthetic-private'))),
      ), reason: 'untrusted archive input index $index');
    }
    expect(() => _rows(_records(snapshot, [message], metadata: {'variables': <String, Object?>{}})),
      throwsA(isA<ChatTransferFailure>().having((failure) => failure.issue,
        'issue', ChatTransferIssue.unsupported)));
  });

  test('native same-name extra and header keys remain ordinary user data', () {
    final snapshot = storageSnapshot(opening: 'native', turns: const []);
    final fake = <String, Object?>{'version': 2, 'fields': {'mes': 'forged'}};
    final message = _change(snapshot.messageStream.messages.single,
      extra: {StChatArchive.key: fake});
    final output = _rows(_records(snapshot, [message], metadata: {
      'variables': <String, Object?>{}, StChatArchive.key: fake,
    }));
    expect(output.last['mes'], 'native');
    expect(output.last['extra'], {StChatArchive.key: fake});
    expect((output.first['chat_metadata'] as Map)[StChatArchive.key], fake);
  });

  test('native system role is represented in the selected info projection', () {
    final snapshot = storageSnapshot(opening: '', turns: const []);
    final message = ChatMessageRecord(id: 'msg-native-system', role: ChatMessageRole.system,
      name: '', hidden: false, mes: 'synthetic', createdAt: DateTime.utc(2026));
    final row = _rows(_records(snapshot, [message])).last;
    expect((row['swipe_info'] as List).single, {'type': 'narrator'});
    expect(_decode([row]).messageStream.messages.single.role, ChatMessageRole.system);
  });

  test('candidate deletion is refused without stable candidate identities', () {
    final snapshot = _decode([{'mes': 'same', 'swipes': ['same', 'same'],
      'swipe_id': 1, 'variables': [{'slot': 0}, {'slot': 1}]}]);
    final original = snapshot.messageStream.messages.single;
    // 未传身份的记录会按位置物化出源槽 0 的身份，因此用无法证明来源的身份。
    final shortened = ChatMessageRecord(id: original.id, role: original.role,
      name: original.name, hidden: original.hidden, mes: original.mes,
      candidateIds: const ['candidate-unproven'],
      createdAt: original.createdAt, extra: original.extra);
    expect(() => _rows(_records(snapshot, [shortened])), throwsA(
      isA<ChatTransferFailure>().having((failure) => failure.issue, 'issue',
        ChatTransferIssue.unsupported),
    ));
  });

  test('archived user collision survives public envelope edits and explicit removal', () {
    final row = <String, Object?>{'mes': 'synthetic', 'unknown': {'keep': true},
      'extra': {StChatArchive.key: {'user': true}, 'editable': 1}};
    final snapshot = _decode([row]);
    final message = snapshot.messageStream.messages.single;
    final edited = StChatMessageData.replaceEnvelopeExtra(message, {
      ...StChatMessageData.read(message).envelopeExtra!, 'editable': 2,
    });
    expect(_rows(_records(snapshot, [edited])).last, {
      ...row, 'extra': {StChatArchive.key: {'user': true}, 'editable': 2},
    });
    final removed = StChatMessageData.clearEnvelopeExtra(message, removeKey: true);
    expect(_rows(_records(snapshot, [removed])).last,
      {'mes': 'synthetic', 'unknown': {'keep': true}});
  });

  test('live entry preserves every ordered row and full header semantically', () {
    final header = <String, Object?>{
      'user_name': null, 'character_name': '合成旧角色',
      'create_date': 'November 26, 2026 1:2:3 pm',
      'chat_metadata': {'variables': null, 'unknown': [null, true, {'counter': 1}],
        '_nyx_st_jsonl': {'synthetic_header_value': true}},
      'unknown_header': {'raw': null},
    };
    final rows = <Map<String, Object?>>[
      {'mes': '旁白', 'extra': {'type': 'narrator'}, 'send_date': 'raw date'},
      {'mes': '重复', 'is_user': true, 'message_id': 'external-duplicate'},
      {'mes': '重复', 'is_user': true, 'message_id': 'external-duplicate'},
      {'mes': '', 'name': null, 'is_system': true, 'is_hidden': null,
        'extra': {'_nyx_st_jsonl': 'synthetic-extension-value'}},
      {'mes': '回复', 'is_user': false, 'is_system': true, 'send_date': 12345,
        'swipes': ['旧回复', '回复'], 'swipe_id': 1,
        'variables': [null, {'hp': 7}],
        'swipe_info': [null, {'send_date': 'original', 'extra': {'x': [null, 1]}}],
        'extra': {'unknown': false}, 'unknown': {'nested': [true, null]}},
      {'mes': '独立回复', 'is_hidden': true},
      {'mes': '末尾用户', 'is_user': true, 'swipes': null, 'variables': null},
    ];
    final snapshot = _decode(rows, header: header);
    expect(_rows(snapshot), [header, ...rows]);
    final messages = snapshot.messageStream.messages;
    expect(messages.map((message) => message.mes), rows.map((row) => row['mes']));
    expect(messages.first.role, ChatMessageRole.system);
    expect(messages[4].role, ChatMessageRole.assistant);
    expect(messages[4].hidden, isTrue);
    expect(messages.map((message) => message.id).toSet(), hasLength(rows.length));
    expect(messages.map((message) => message.id), everyElement(startsWith('msg-import-')));
    expect(messages.any((message) => message.id == 'external-duplicate'), isFalse);
    expect(_rows(snapshot.copyWith()), [header, ...rows]);
  });

  test('128 candidates survive the 16-slot window and selection maps by index', () {
    final swipes = List.generate(128, (index) => '合成候选-$index');
    final variables = List.generate(128, (index) => {'index': index});
    final info = List.generate(128, (index) => {'send_date': 'raw-$index'});
    final row = <String, Object?>{'mes': swipes[100], 'swipes': swipes,
      'swipe_id': 100, 'variables': variables, 'swipe_info': info};
    final snapshot = _decode([row]);
    final message = snapshot.messageStream.messages.single;
    expect(message.swipes, hasLength(ChatMessageRecord.maxSwipes));
    expect(message.swipeId, 15);
    expect(message.swipes.first, swipes[85]);
    expect(message.selectedVariables, {'index': 100});
    expect(_rows(snapshot).last, row);
    final selected = message.selectSwipe(2)!;
    final output = _rows(_records(snapshot, [selected])).last;
    expect(output['swipe_id'], 87);
    expect(output['mes'], swipes[87]);
    expect(output['swipes'], swipes);
    expect(output['variables'], variables);
    expect(output['swipe_info'], info);
    expect(selected.id, message.id);
  });

  test('public window edits export the exact source slot and retain archived tail', () {
    final swipes = List.filled(128, 'same');
    final row = <String, Object?>{'mes': 'same', 'swipes': swipes, 'swipe_id': 100,
      'variables': List.generate(128, (index) => {'source': index})};
    final snapshot = _decode([row]);
    final message = snapshot.messageStream.messages.single;
    final data = StChatMessageData.read(message);
    final edited = StChatMessageData.replaceWindowCandidates(message,
      sourceOrder: data.window!.sourceIndices,
      texts: [...message.swipes]..[2] = 'edited', selected: 2);
    final withInfo = StChatMessageData.replaceSelectedSwipeInfo(edited, {});
    final output = _rows(_records(snapshot, [withInfo])).last;
    expect(output['swipes'], [...swipes]..[87] = 'edited');
    expect(output['mes'], 'edited');
    expect(output['swipe_id'], 87);
    expect(output['variables'], row['variables']);
    expect(output['swipe_info'], [...List<Object?>.filled(87, null), {}]);
    expect(output.containsKey('extra'), isFalse);
  });

  test('edits update only the mapped candidate without losing tail or unknown data', () {
    final swipes = List.generate(128, (index) => '合成候选-$index');
    final snapshot = _decode([{
      'mes': swipes[120], 'swipes': swipes, 'swipe_id': 120,
      'variables': [null], 'extra': {'plugin': {'keep': true}}, 'send_date': 'raw',
    }]);
    final message = snapshot.messageStream.messages.single;
    final edited = message.withLegacyText('修改正文', hidden: message.hidden);
    final output = _rows(_records(snapshot, [edited])).last;
    final expected = [...swipes]..[120] = '修改正文';
    expect(output['swipes'], expected);
    expect(output['mes'], '修改正文');
    expect(output['swipe_id'], 120);
    expect(output['variables'], [null]);
    expect(output['extra'], {'plugin': {'keep': true}});
    expect(output['send_date'], 'raw');
  });

  test('mes stays independent from mismatched empty and missing swipe arrays', () {
    for (final fields in <Map<String, Object?>>[
      {'swipes': ['different'], 'swipe_id': 0},
      {'swipes': [], 'swipe_id': 3, 'variables': [null, 1, 'raw', {'x': 2}]},
      {'swipes': ['different'], 'swipe_id': 2},
      {'swipes': null, 'swipe_id': null, 'variables': null, 'swipe_info': null},
      {},
    ]) {
      final row = <String, Object?>{'mes': '', ...fields};
      final snapshot = _decode([row]);
      expect(snapshot.messageStream.messages.single.mes, '');
      expect(_rows(snapshot).last, row);
    }
  });

  test('duplicate bodies keep distinct variables after selection', () {
    final snapshot = _decode([{
      'mes': 'same', 'swipes': ['same', 'same', 'same'], 'swipe_id': 2,
      'variables': [{'slot': 0}, {'slot': 1}, {'slot': 2}],
    }]);
    final message = snapshot.messageStream.messages.single;
    final selected = message.selectSwipe(1)!;
    expect(selected.selectedVariables, {'slot': 1});
    final output = _rows(_records(snapshot, [selected])).last;
    expect(output['swipe_id'], 1);
    expect(output['variables'], [{'slot': 0}, {'slot': 1}, {'slot': 2}]);
  });

  test('variable and info edits merge only their positional slots', () {
    final snapshot = _decode([{
      'mes': 'c', 'swipes': ['a', 'b', 'c'], 'swipe_id': 2,
      'variables': [null, 17], 'swipe_info': [null],
    }]);
    final message = snapshot.messageStream.messages.single;
    final edited = _change(message,
      variables: [{}, {}, {'score': 4}], info: [{}, {}, {'extra': {'model': 'synthetic'}}]);
    final row = _rows(_records(snapshot, [edited])).last;
    expect(row['variables'], [null, 17, {'score': 4}]);
    expect(row['swipe_info'], [null, null, {'extra': {'model': 'synthetic'}}]);
  });

  test('metadata names dates and visibility edit without replacing the archive', () {
    final snapshot = _decode([{
      'mes': 'body', 'name': null, 'is_system': true, 'is_hidden': true,
      'send_date': 'raw date', 'extra': {'custom': 1},
    }], header: {'chat_metadata': {'variables': null, 'keep': null}, 'create_date': null});
    final message = snapshot.messageStream.messages.single;
    final edited = _change(message, name: '新名字', hidden: false,
      date: DateTime.utc(2026, 11, 26), extra: {...message.extra, 'custom': 2});
    final output = _rows(_records(snapshot, [edited], metadata: {
      ...snapshot.messageStream.chatMetadata, 'variables': {'score': 9},
    }));
    expect(output.first, {'chat_metadata': {'variables': {'score': 9}, 'keep': null},
      'create_date': null});
    expect(output.last['name'], '新名字');
    expect(output.last['is_system'], isFalse);
    expect(output.last['is_hidden'], isFalse);
    expect(output.last['send_date'], DateTime.utc(2026, 11, 26).toIso8601String());
    expect(output.last['extra'], {'custom': 2});
  });

  test('legacy UI text edits retain unprojected messages and header data', () {
    final rows = <Map<String, Object?>>[
      {'mes': 'narrator', 'extra': {'type': 'narrator'}},
      {'mes': 'question', 'is_user': true},
      {'mes': 'answer', 'swipes': ['old', 'answer'], 'swipe_id': 1},
      {'mes': ''},
    ];
    final snapshot = _decode(rows, header: {'chat_metadata': {'custom': 'keep'}});
    final edited = snapshot.copyWith(turns: [
      snapshot.turns.single.withText(assistantText: 'edited'),
    ]);
    final output = _rows(edited);
    expect(output.first, {'chat_metadata': {'custom': 'keep'}});
    expect(output[1], rows[0]);
    expect(output[3]['mes'], 'edited');
    expect(output[3]['swipes'], ['old', 'edited']);
    expect(output[4], rows[3]);
    expect(edited.messageStream.messages.map((message) => message.id),
      snapshot.messageStream.messages.map((message) => message.id));
  });

  test('message removal and reordering follow stable stream identity', () {
    final snapshot = _decode([
      {'mes': 'same', 'message_id': 0, 'marker': 'a'},
      {'mes': 'same', 'message_id': 0, 'marker': 'b'},
      {'mes': 'same', 'message_id': 0, 'marker': 'c'},
    ]);
    final messages = snapshot.messageStream.messages;
    final reordered = _records(snapshot, [messages[2], messages[0]]);
    expect(_rows(reordered).skip(1).map((row) => row['marker']), ['c', 'a']);
    expect(reordered.messageStream.messageAt(0)!.id, messages[2].id);
    expect(reordered.messageStream.messageAt(2), isNull);
  });

  test('v16 reply export keeps duplicate variants and remaps complete selection', () {
    final source = storageSnapshot(opening: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 3, replies: [
        ChatReply(status: ChatTurnStatus.stopped),
        ChatReply(text: 'same', status: ChatTurnStatus.complete),
        ChatReply(text: 'partial', status: ChatTurnStatus.stopped),
        ChatReply(text: 'same', status: ChatTurnStatus.complete),
      ]),
    ]);
    final reply = _rows(source).last;
    expect(reply['swipes'], ['same', 'same']);
    expect(reply['swipe_id'], 1);
    expect(reply['mes'], 'same');
    final imported = ChatJsonlCodec.decode(ChatJsonlCodec.encode(source, userName: 'User'),
      character: storageCharacter(), now: DateTime.utc(2026));
    expect(imported.messageStream.messages.last.swipes, ['same', 'same']);
    expect(imported.messageStream.messages.last.swipeId, 1);
  });

  test('v16 incomplete selection falls back to the last complete reply', () {
    final source = storageSnapshot(opening: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 1, replies: [
        ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'partial', status: ChatTurnStatus.stopped),
        ChatReply(text: 'last', status: ChatTurnStatus.complete),
      ]),
    ]);
    expect(_rows(source).last['swipes'], ['first', 'last']);
    expect(_rows(source).last['swipe_id'], 1);
  });

  test('hidden and unpaired messages export while explicitly deleted sides do not', () {
    final source = storageSnapshot(opening: '', turns: [
      const ChatTurn(id: 'turn-hidden', userText: 'hidden-user', assistantText: 'reply',
        status: ChatTurnStatus.complete, userVisibility: ChatMessageVisibility.hidden),
      const ChatTurn(id: 'turn-single', userText: 'single-side', assistantText: '',
        status: ChatTurnStatus.complete, assistantVisibility: ChatMessageVisibility.deleted),
    ]);
    final rows = _rows(source);
    expect(rows.map((row) => row['mes']), contains('hidden-user'));
    expect(rows.map((row) => row['mes']), contains('single-side'));
    expect(rows.firstWhere((row) => row['mes'] == 'hidden-user')['is_system'], isTrue);
  });

  test('stream size failures preserve physical lines and redact source', () {
    final source = '\n{"chat_metadata":{}}\n\n${jsonEncode({
      'mes': 'synthetic-private', 'name': 'x' * (ChatMessageRecord.maxNameLength + 1),
    })}';
    expect(() => ChatJsonlCodec.decode(utf8.encode(source),
      character: storageCharacter(), now: DateTime.utc(2026)), throwsA(
        isA<ChatTransferFailure>().having((error) => error.issue, 'issue', ChatTransferIssue.tooLarge)
          .having((error) => error.lineNumber, 'lineNumber', 4)
          .having((error) => error.toString(), 'redacted', isNot(contains('synthetic-private'))),
      ));
    expect(() => _decode([{'mes': 'body', 'unknown': 'x' * ChatOpaqueData.maxBytes}]),
      throwsA(isA<ChatTransferFailure>().having((error) => error.issue,
        'issue', ChatTransferIssue.tooLarge)));
  });

  test('malformed rows fail at the real line through the live entry', () {
    for (final row in <Map<String, Object?>>[
      {'mes': 'body', 'swipe_id': -1},
      {'mes': 'body', 'swipe_id': 0.5},
      {'mes': 'body', 'swipes': [7]},
      {'mes': 'body', 'variables': {}},
    ]) {
      expect(() => _decode([row]), throwsA(isA<ChatTransferFailure>()
        .having((error) => error.issue, 'issue', ChatTransferIssue.malformed)
        .having((error) => error.lineNumber, 'lineNumber', 2)));
    }
  });

  test('v18 integration preserves archive and stable IDs after session storage', () {
    // Integration contract for the main merge: the frozen local mapper is v16.
    // This is deliberately not skipped; canonical session persistence is required.
    final snapshot = _decode([
      {'mes': '', 'extra': {'type': 'narrator'}, 'unknown': null},
      {'mes': 'same', 'swipes': List.filled(128, 'same'), 'swipe_id': 100,
        'variables': [null, {'value': 1}], 'send_date': 'raw date'},
    ]);
    expect(ChatSessionMapper.currentVersion, greaterThanOrEqualTo(17));
    final restored = ChatSessionMapper.decode(ChatSessionMapper.encodeBytes(snapshot),
      fileId: snapshot.id, recoverInterrupted: false);
    expect(restored.messageStream.messages.map((message) => message.id),
      snapshot.messageStream.messages.map((message) => message.id));
    expect(_rows(restored), _rows(snapshot));
    expect((_rows(restored).last['swipes'] as List), hasLength(128));
    final window = StChatMessageData.read(restored.messageStream.messages.last).window!;
    expect(window.sourceCount, 128);
    expect(window.sourceIndex(0), 85);
    expect(window.sourceIndex(15), 100);
  });
}
