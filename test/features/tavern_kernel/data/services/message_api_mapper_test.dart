// 覆盖 TH 公开字段、候选元数据来源、原始归档隔离和严格参数边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_host_port.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_planner.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_view_source.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/message_api_mapper.dart';

final class _Projection implements MessageApiProjectionPort {
  @override
  ChatMessageStream rebuild({required ChatMessageStream before,
      required List<ChatMessageRecord> messages}) => ChatMessageStream(messages: messages,
    chatMetadata: before.chatMetadata, characterVariables: before.characterVariables);
}

Matcher _invalid() => throwsA(isA<MessageApiFailure>()
  .having((error) => error.code, 'code', MessageApiError.invalid));

MessageApiViewMetadata _metadata({Map<String, Object?> envelopeExtra = const {},
    List<MessageApiSwipeInfoPresence> presence = const [
      MessageApiSwipeInfoPresence.value, MessageApiSwipeInfoPresence.value,
    ]}) => MessageApiViewMetadata(envelopeExtra: envelopeExtra, swipeInfoPresence: presence);

void main() {
  test('the two public views expose exactly their declared fields and round trip a full value', () {
    final record = ChatMessageRecord(id: 'msg-stable', role: ChatMessageRole.system,
      name: 'Narrator', hidden: true, mes: '', swipes: const ['other', ''], swipeId: 1,
      createdAt: DateTime.parse('2026-11-26T08:09:10.123456Z'),
      variables: const [{'v': 1}, {'v': 2}],
      swipeInfo: const [{'send_date': 'first'}, {'type': 'narrator', 'unknown_info': [1, true]}],
      extra: const {'_nyx_st_jsonl': {'archive': 'internal'}, 'unknown': {'nested': [null, 'text']},
        'hidden': 'opaque', 'mes': {'opaque': true}, 'id': 'opaque-id'});
    final before = ChatMessageStream(messages: [record]);
    final metadata = _metadata();
    final wire = KernelProtocol.object(MessageApiMapper.view(0, record, metadata, includeSwipes: true));
    expect(wire.keys.toSet(), {'message_id', 'name', 'role', 'is_hidden',
      'swipe_id', 'swipes', 'swipes_data', 'swipes_info'});
    final selected = MessageApiMapper.view(0, record, metadata, includeSwipes: false);
    expect(selected.keys.toSet(), {'message_id', 'name', 'role', 'is_hidden', 'message', 'data', 'extra'});
    expect(selected['extra'], {'type': 'narrator', 'unknown_info': [1, true]});
    expect(selected['data'], {'v': 2});
    expect(selected['role'], 'system');
    final patch = MessageApiMapper.patch(wire);
    final plan = MessageApiPlanner(projection: _Projection()).set(before, [patch],
      viewSource: MessageApiViewSource({record.id: metadata}, completeCandidateSet: true));
    expect(plan.changed, isFalse);
    expect(identical(plan.after.messages.single, record), isTrue);
    expect(patch.swipesData, record.variables);
    expect(patch.swipeInfo, record.swipeInfo);
    expect(patch.extra, isNull);
  });

  test('partial read edit changes selected text and keeps candidate metadata', () {
    final record = ChatMessageRecord(id: 'msg-stable', role: ChatMessageRole.assistant,
      name: 'Name', hidden: false, mes: 'second', swipes: const ['first', 'second'], swipeId: 1,
      createdAt: DateTime.utc(2026), variables: const [{'a': 1}, {'a': 2}],
      swipeInfo: const [{'s': 'one'}, {'s': 'two'}], extra: const {'unknown': true});
    final metadata = _metadata();
    final view = {...MessageApiMapper.view(0, record, metadata, includeSwipes: false), 'message': 'updated'};
    final plan = MessageApiPlanner(projection: _Projection()).set(ChatMessageStream(messages: [record]),
      [MessageApiMapper.patch(KernelProtocol.object(view))],
      viewSource: MessageApiViewSource({record.id: metadata}, completeCandidateSet: true));
    expect(plan.after.messages.single.swipes, ['first', 'updated']);
    expect(plan.after.messages.single.swipeInfo, record.swipeInfo);
    expect(plan.after.messages.single.variables, record.variables);
    expect(plan.after.messages.single.extra, record.extra);
  });

  test('a replacement targets the new selection and preserves the envelope and other candidate', () {
    final record = ChatMessageRecord(id: 'msg-stable', role: ChatMessageRole.assistant,
      name: 'Name', hidden: false, mes: 'first', swipes: const ['first', 'second'],
      createdAt: DateTime.utc(2026), swipeInfo: const [{'a': 1}, {'b': 2}],
      extra: const {'_nyx_st_jsonl': {'internal': true}, 'unknown_envelope': [1, 2]});
    final before = ChatMessageStream(messages: [record]);
    final metadata = _metadata(envelopeExtra: const {'fallback': true});
    final source = MessageApiViewSource({record.id: metadata}, completeCandidateSet: true);
    final planner = MessageApiPlanner(projection: _Projection());
    Map<String, Object?> view(ChatMessageRecord value, MessageApiViewSource viewSource) =>
      MessageApiMapper.view(0, value, viewSource.forRecord(value), includeSwipes: false);
    expect(view(record, source)['extra'], {'a': 1});
    final patch = MessageApiMapper.patch({'message_id': 0, 'swipe_id': 1,
      'extra': {'_nyx_st_jsonl': 'ordinary user value', 'type': 'narrator'}});
    final plan = planner.set(before, [patch], viewSource: source);
    final after = plan.after.messages.single;
    expect(after.swipeInfo.first, {'a': 1});
    expect(after.extra, record.extra);
    expect(plan.afterViewSource.forRecord(after).envelopeExtra, {'fallback': true});
    expect(view(after, plan.afterViewSource)['extra'],
      {'_nyx_st_jsonl': 'ordinary user value', 'type': 'narrator'});
    expect(view(after, plan.afterViewSource)['role'], 'system');
    final restored = planner.set(plan.after, [MessageApiMapper.patch({'message_id': 0, 'swipe_id': 0})],
      viewSource: plan.afterViewSource);
    expect(view(restored.after.messages.single, restored.afterViewSource)['extra'], {'a': 1});
    expect(view(restored.after.messages.single, restored.afterViewSource)['role'], 'assistant');
    expect(() => MessageApiMapper.patch({'message_id': 0, '_nyx_st_jsonl': {'internal': false}}), _invalid());
  });

  test('only absent and null fall back; explicit empty metadata masks the narrator fallback', () {
    final record = ChatMessageRecord(id: 'msg-imported', role: ChatMessageRole.assistant,
      name: 'Imported', hidden: true, mes: 'absent', swipes: const ['absent', 'null', 'empty'],
      createdAt: DateTime.utc(2026), swipeInfo: const [{}, {}, {}],
      extra: const {'_nyx_st_jsonl': {'extra': {'archive': 'private'}}});
    final metadata = _metadata(envelopeExtra: const {'type': 'narrator', 'tail': true},
      presence: const [MessageApiSwipeInfoPresence.absent, MessageApiSwipeInfoPresence.explicitNull,
        MessageApiSwipeInfoPresence.value]);
    for (final index in [0, 1, 2]) {
      final picked = record.selectSwipe(index)!;
      final view = MessageApiMapper.view(0, picked, metadata, includeSwipes: false);
      expect(view['extra'], index == 2 ? isEmpty : {'type': 'narrator', 'tail': true});
      expect(view['role'], index == 2 ? 'assistant' : 'system');
    }
    final source = MessageApiViewSource({record.id: metadata}, completeCandidateSet: true);
    final planner = MessageApiPlanner(projection: _Projection());
    final plan = planner.set(ChatMessageStream(messages: [record]), [MessageApiMapper.patch({
      'message_id': 0, 'swipe_id': 1, 'role': 'assistant',
    })], viewSource: source);
    final edited = plan.after.messages.single;
    expect(edited.swipeInfo, [{}, {'tail': true}, {}]);
    expect(plan.afterViewSource.forRecord(edited).swipeInfoPresence,
      [MessageApiSwipeInfoPresence.absent, MessageApiSwipeInfoPresence.value, MessageApiSwipeInfoPresence.value]);
    expect(metadata.swipeInfoPresence[1], MessageApiSwipeInfoPresence.explicitNull);
    expect(metadata.envelopeExtra, {'type': 'narrator', 'tail': true});
  });

  test('aliases must agree and explicit nulls are not omitted values', () {
    expect(() => MessageApiMapper.patch({'message_id': 0, 'message': 'one', 'mes': 'two'}), _invalid());
    expect(() => MessageApiMapper.patch({'message_id': 0, 'variables': {'a': 1}, 'data': {'a': 2}}), _invalid());
    expect(() => MessageApiMapper.patch({'message_id': 0, 'is_hidden': null}), _invalid());
    expect(() => MessageApiMapper.patch({'message_id': 0, 'extra': null}), _invalid());
    expect(() => MessageApiMapper.patch({'message_id': 0, 'swipe_info': null}), _invalid());
    expect(MessageApiMapper.patch({'message_id': 0, 'message': '', 'mes': ''}).message, '');
  });

  test('array null and empty writes preserve presence and extra replaces instead of merging', () {
    final record = ChatMessageRecord(id: 'msg-presence', role: ChatMessageRole.assistant,
      name: 'Name', hidden: false, mes: 'third', swipeId: 2,
      swipes: const ['first', 'second', 'third'], createdAt: DateTime.utc(2026),
      swipeInfo: const [{}, {}, {'old': true}],
      extra: const {'_nyx_st_jsonl': {'private': true}, 'unknown_envelope': [1, null]});
    final before = ChatMessageStream(messages: [record]);
    final metadata = _metadata(envelopeExtra: const {'type': 'narrator', 'fallback': true},
      presence: const [MessageApiSwipeInfoPresence.absent, MessageApiSwipeInfoPresence.explicitNull,
        MessageApiSwipeInfoPresence.value]);
    final source = MessageApiViewSource({record.id: metadata}, completeCandidateSet: true);
    final planner = MessageApiPlanner(projection: _Projection());
    final written = planner.set(before, [MessageApiMapper.patch({
      'message_id': 0, 'swipes_info': [null, <String, Object?>{}, {'new': true}],
    })], viewSource: source);
    final value = written.after.messages.single;
    expect(value.swipeInfo, [{}, {}, {'new': true}]);
    expect(written.afterViewSource.forRecord(value).swipeInfoPresence,
      [MessageApiSwipeInfoPresence.explicitNull, MessageApiSwipeInfoPresence.value,
        MessageApiSwipeInfoPresence.value]);
    expect(metadata.swipeInfoPresence.first, MessageApiSwipeInfoPresence.absent);
    expect(record.swipeInfo.last, {'old': true});
    expect(value.extra, record.extra);
    final cleared = planner.set(written.after, [MessageApiMapper.patch({
      'message_id': 0, 'extra': <String, Object?>{},
    })], viewSource: written.afterViewSource);
    expect(cleared.after.messages.single.swipeInfo, [{}, {}, {}]);
    for (final index in [0, 1, 2]) {
      final switched = planner.set(cleared.after, [MessageApiMapper.patch({
        'message_id': 0, 'swipe_id': index,
      })], viewSource: cleared.afterViewSource);
      final selected = switched.after.messages.single;
      final view = MessageApiMapper.view(0, selected,
        switched.afterViewSource.forRecord(selected), includeSwipes: false);
      expect(view['extra'], index == 0 ? {'type': 'narrator', 'fallback': true} : isEmpty);
      expect(view['role'], index == 0 ? 'system' : 'assistant');
      expect(selected.extra, record.extra);
      expect(selected.swipeInfo, [{}, {}, {}]);
    }
    expect(() => planner.set(before, [MessageApiMapper.patch({
      'message_id': 0, 'swipes_info': [null, null, null], 'extra': <String, Object?>{},
    })], viewSource: source), _invalid());
  });

  test('narrator comes from selected type and the user flag retains priority', () {
    for (final role in [ChatMessageRole.assistant, ChatMessageRole.user]) {
      final record = ChatMessageRecord(id: 'msg-role', role: role, name: 'Role',
        hidden: false, mes: '', createdAt: DateTime.utc(2026),
        swipeInfo: const [{'type': 'narrator', 'is_narrator': false}]);
      final metadata = _metadata(presence: const [MessageApiSwipeInfoPresence.value]);
      expect(MessageApiMapper.view(0, record, metadata, includeSwipes: false)['role'],
        role == ChatMessageRole.user ? 'user' : 'system');
    }
    final record = ChatMessageRecord(id: 'msg-legacy', role: ChatMessageRole.system,
      name: 'Legacy', hidden: true, mes: '', createdAt: DateTime.utc(2026),
      swipeInfo: const [{'is_narrator': true}]);
    expect(MessageApiMapper.view(0, record,
      _metadata(presence: const [MessageApiSwipeInfoPresence.value]), includeSwipes: false)['role'],
      'assistant');
    expect(() => MessageApiMapper.patch({'message_id': 0, 'is_narrator': true}), _invalid());
  });

  test('authority and stable id fields cannot be smuggled as top-level opaque data', () {
    for (final key in ['id', 'stable_id', 'capabilities', 'lease', 'sessionId', 'epoch', 'revision', 'opId']) {
      expect(() => MessageApiMapper.patch({'message_id': 0, key: 'spoofed'}), _invalid());
    }
  });

  test('dates use exact UTC ISO strings and reject normalization or precision loss', () {
    for (final value in ['2026-02-30T00:00:00.000Z', '2026-01-01',
      '2026-01-01T00:00:00Z', '2026-01-01T00:00:00.000+00:00', 1]) {
      expect(() => MessageApiMapper.date(value), _invalid());
    }
    expect(MessageApiMapper.date('2026-01-01T00:00:00.001Z').millisecond, 1);
  });

  test('query ranges are closed and strict delete ranges never clamp stale indices', () {
    expect(MessageApiMapper.range('-3--1').indices(4), [1, 2, 3]);
    expect(MessageApiMapper.range('0-').indices(4), [0, 1, 2, 3]);
    expect(MessageApiMapper.deletionIds('0--1', 0), isEmpty);
    expect(MessageApiMapper.deletionIds('-2--1', 4), [2, 3]);
    expect(() => MessageApiMapper.deletionIds('0-99', 4), throwsA(isA<MessageApiFailure>()
      .having((error) => error.code, 'code', MessageApiError.stale)));
    expect(() => MessageApiMapper.range('invalid-range'), _invalid());
    expect(MessageApiMapper.query({'range': '0-{{lastMessageId}}'}).range.indices(3), [0, 1, 2]);
    expect(MessageApiMapper.query({'range': '{{lastMessageId}}'}).range.indices(3), [2]);
    expect(MessageApiMapper.query({'range': '{{lastMessageId}}'}).range.indices(0), isEmpty);
    for (final input in ['0-{{lastMessageId + 1}}', '{{lastMessageId}}\n', '-9223372036854775808',
      '0-${List.filled(64, '0').join()}']) {
      expect(() => MessageApiMapper.query({'range': input}), _invalid());
    }
  });

  test('draft data survives, insert aliases agree, and indexed creation is refused', () {
    final drafts = MessageApiMapper.drafts([{'role': 'system', 'message': '', 'extra': {'custom': [1, 2]}}]);
    expect(drafts.single.role, ChatMessageRole.system);
    expect(drafts.single.patch.extra, {'custom': [1, 2]});
    expect(() => MessageApiMapper.drafts([{'role': 'user', 'message_id': 0, 'message': 'x'}]), _invalid());
    expect(MessageApiMapper.insertionIndex({'insert_before': 'end'}, 3), 3);
    expect(MessageApiMapper.insertionIndex({'insert_at': 1}, 3), 1);
    expect(MessageApiMapper.insertionIndex({'insert_before': 0, 'insert_at': 0}, 3), 0);
    expect(() => MessageApiMapper.insertionIndex({'insert_before': 0, 'insert_at': 'end'}, 3), _invalid());
  });
}
