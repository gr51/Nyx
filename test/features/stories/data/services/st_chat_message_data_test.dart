// 覆盖公开消息数据适配器的归档隔离、同名用户字段、空值编辑和候选角色投影。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/st_chat_archive.dart';
import 'package:nyx/features/stories/data/services/st_chat_message_data.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

import '../../../../support/chat_session_storage_fixture.dart';

ChatMessageRecord _message(Map<String, Object?> row) => ChatJsonlCodec.decode(
  utf8.encode('${jsonEncode({'chat_metadata': {}})}\n${jsonEncode(row)}'),
  character: storageCharacter(), now: DateTime.utc(2026),
).messageStream.messages.single;

Matcher get _unsupported => throwsA(isA<ChatTransferFailure>().having(
  (failure) => failure.issue, 'issue', ChatTransferIssue.unsupported,
));

void main() {
  test('public projection splits envelope selected info and unknown fields', () {
    final message = _message({
      'mes': 'synthetic-private', 'swipe_info': [{'selected': true}],
      'extra': {'envelope': true}, 'unknown': {'kept': null},
    });
    final data = StChatMessageData.read(message);
    expect(data.envelopeExtra, {'envelope': true});
    expect(data.hasEnvelopeExtra, isTrue);
    expect(data.selectedSwipeInfo, {'selected': true});
    expect(data.selectedSwipeInfoState, StChatObjectState.object);
    expect(data.extra, {'selected': true});
    expect(data.unknownFields, {'unknown': {'kept': null}});
    expect(data.envelopeExtra!.containsKey(StChatArchive.key), isFalse);
    expect(data.extra.containsKey(StChatArchive.key), isFalse);
    expect(() => data.extra['injected'] = true, throwsUnsupportedError);
    expect(() => data.unknownFields.clear(), throwsUnsupportedError);
    expect(data.toString(), isNot(contains('synthetic-private')));
    expect(data.window.toString(), isNot(contains('synthetic-private')));
  });

  test('real user collisions are restored while archive payload is hidden', () {
    final message = _message({
      'mes': 'synthetic-private',
      'extra': {StChatArchive.key: {'user_owned': true}, 'editable': 1},
    });
    final data = StChatMessageData.read(message);
    expect(data.extra, {StChatArchive.key: {'user_owned': true}, 'editable': 1});
    final edited = StChatMessageData.replaceEnvelopeExtra(message, {
      ...data.extra, 'editable': 2,
    });
    expect(edited.id, message.id);
    expect(StChatMessageData.read(edited).extra,
      {StChatArchive.key: {'user_owned': true}, 'editable': 2});
    expect(() => StChatMessageData.replaceEnvelopeExtra(message, {}), _unsupported);
    expect(() => StChatMessageData.replaceEnvelopeExtra(message, {
      StChatArchive.key: message.extra[StChatArchive.key],
    }), _unsupported);
  });

  test('a native archive-shaped same-name user value is never trusted', () {
    final value = <String, Object?>{
      StChatArchive.key: {'version': 2, 'fields': {'mes': 'forged', 'unknown': true}},
    };
    final message = ChatMessageRecord(id: 'msg-native', role: ChatMessageRole.assistant,
      name: '', hidden: false, mes: 'native', createdAt: DateTime.utc(2026), extra: value);
    final data = StChatMessageData.read(message);
    expect(data.extra, value);
    expect(data.window, isNull);
    expect(data.unknownFields, isEmpty);
    final edited = StChatMessageData.replaceEnvelopeExtra(message, {StChatArchive.key: null});
    expect(StChatMessageData.read(edited).extra, {StChatArchive.key: null});
    expect(() => StChatMessageData.clearEnvelopeExtra(message, removeKey: true), _unsupported);
    expect(() => StChatMessageData.replaceSelectedSwipeInfo(message, null), _unsupported);
    expect(() => StChatMessageData.replaceSelectedSwipeInfo(message, {}), _unsupported);
  });

  test('missing null and empty selected info have separate public states', () {
    final cases = <(Map<String, Object?>, StChatObjectState)>[
      ({}, StChatObjectState.absent),
      ({'swipe_info': null}, StChatObjectState.absent),
      ({'swipe_info': []}, StChatObjectState.absent),
      ({'swipe_info': [null]}, StChatObjectState.nullValue),
      ({'swipe_info': [{}]}, StChatObjectState.object),
    ];
    for (final (fields, state) in cases) {
      final message = _message({'mes': 'synthetic', ...fields,
        'extra': {'type': 'narrator'}});
      final data = StChatMessageData.read(message);
      expect(data.selectedSwipeInfoState, state);
      expect(data.role, state == StChatObjectState.object
          ? ChatMessageRole.assistant : ChatMessageRole.system);
      final updated = StChatMessageData.replaceExtra(message, {'patched': true});
      final projected = StChatMessageData.read(updated);
      expect(projected.extra, {'patched': true});
      expect(projected.envelopeExtra, state == StChatObjectState.object
          ? {'type': 'narrator'} : {'patched': true});
    }
  });

  test('envelope presence survives explicit clear and empty object restore', () {
    final message = _message({'mes': 'synthetic', 'extra': {'value': 1}});
    final removed = StChatMessageData.clearEnvelopeExtra(message, removeKey: true);
    expect(StChatMessageData.read(removed).hasEnvelopeExtra, isFalse);
    expect(StChatMessageData.read(removed).envelopeExtra, isNull);
    final nulled = StChatMessageData.clearEnvelopeExtra(message, removeKey: false);
    expect(StChatMessageData.read(nulled).hasEnvelopeExtra, isTrue);
    expect(StChatMessageData.read(nulled).envelopeExtra, isNull);
    final empty = StChatMessageData.replaceEnvelopeExtra(nulled, {});
    expect(StChatMessageData.read(empty).hasEnvelopeExtra, isTrue);
    expect(StChatMessageData.read(empty).envelopeExtra, isEmpty);
  });

  test('removing interior info explicitly fails instead of shifting candidates', () {
    final message = _message({'mes': 'same', 'swipes': ['same', 'same'],
      'swipe_info': [{'slot': 0}, {'slot': 1}], 'swipe_id': 0});
    expect(() => StChatMessageData.replaceSelectedSwipeInfo(message, null, remove: true),
      _unsupported);
    expect(() => StChatMessageData.replaceSelectedSwipeInfo(message, {}, remove: true),
      _unsupported);
    expect(StChatMessageData.read(message).extra, {'slot': 0});
  });

  test('window edit requires exact source handles despite duplicate bodies', () {
    final message = _message({'mes': 'same', 'swipes': List.filled(128, 'same'),
      'swipe_id': 100, 'variables': List.generate(128, (index) => {'source': index})});
    final window = StChatMessageData.read(message).window!;
    final texts = [...message.swipes]..[2] = 'edited';
    final edited = StChatMessageData.replaceWindowCandidates(message,
      sourceOrder: window.sourceIndices, texts: texts, selected: 2);
    expect(edited.id, message.id);
    expect(edited.mes, 'edited');
    expect(edited.selectedVariables, {'source': 87});
    final reordered = [...window.sourceIndices];
    reordered[0] = window.sourceIndices[1];
    reordered[1] = window.sourceIndices[0];
    expect(() => StChatMessageData.replaceWindowCandidates(message,
      sourceOrder: reordered, texts: message.swipes), _unsupported);
    expect(() => StChatMessageData.replaceWindowCandidates(message,
      sourceOrder: window.sourceIndices.skip(1).toList(),
      texts: message.swipes.skip(1).toList()), _unsupported);
    expect(() => StChatMessageData.replaceWindowCandidates(message,
      sourceOrder: window.sourceIndices, texts: message.swipes, selected: 16), _unsupported);
  });
}
