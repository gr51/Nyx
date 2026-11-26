// 使用真实消息记录覆盖批量原子规划、稳定身份、旋转、候选往返和投影拒绝。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_host_port.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_patch.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_planner.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_query.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_view_source.dart';

final class _Projection implements MessageApiProjectionPort {
  bool reject = false;
  bool reorder = false;
  @override
  ChatMessageStream rebuild({required ChatMessageStream before,
      required List<ChatMessageRecord> messages}) {
    if (reject || before.turnLinks.isNotEmpty || before.openingMessageId != null) {
      throw const MessageApiFailure(MessageApiError.unavailable);
    }
    return ChatMessageStream(messages: reorder ? messages.reversed.toList() : messages,
      chatMetadata: before.chatMetadata, characterVariables: before.characterVariables);
  }
}

ChatMessageRecord _record(String id, {ChatMessageRole role = ChatMessageRole.assistant,
    bool hidden = false, Map<String, Object?> info = const {'unknown': {'nested': true}}}) => ChatMessageRecord(
  id: 'msg-$id', role: role, name: 'name-$id', hidden: hidden, mes: 'selected-$id',
  createdAt: DateTime.utc(2026, 1, 2), swipes: ['first-$id', 'selected-$id'], swipeId: 1,
  variables: const [{'v': 0}, {'v': 1}],
  swipeInfo: [{'date': 'first'}, info],
);

MessageApiViewSource _source(ChatMessageStream stream) => MessageApiViewSource({
  for (final record in stream.messages)
    record.id: MessageApiViewMetadata(envelopeExtra: const {},
      swipeInfoPresence: const [MessageApiSwipeInfoPresence.value, MessageApiSwipeInfoPresence.value]),
}, completeCandidateSet: true);

Matcher _fails(MessageApiError code) => throwsA(isA<MessageApiFailure>()
  .having((error) => error.code, 'code', code));

void main() {
  late _Projection projection;
  late MessageApiPlanner planner;
  late ChatMessageStream before;
  late MessageApiViewSource source;
  setUp(() {
    projection = _Projection();
    planner = MessageApiPlanner(projection: projection);
    before = ChatMessageStream(messages: [_record('a'), _record('b'), _record('c')],
      chatMetadata: const {'variables': {'chat': 1}, 'unknown': ['keep']},
      characterVariables: const {'character': true});
    source = _source(before);
  });

  test('invalid last patch and aliased duplicate target leave every original intact', () {
    final originals = [...before.messages];
    expect(() => planner.set(before, [
      MessageApiPatch(messageId: 0, message: 'changed'),
      MessageApiPatch(messageId: 99, message: 'invalid'),
    ], viewSource: source), _fails(MessageApiError.stale));
    expect(() => planner.set(before, [
      MessageApiPatch(messageId: 2, message: 'one'),
      MessageApiPatch(messageId: -1, message: 'two'),
    ], viewSource: source), _fails(MessageApiError.invalid));
    expect(before.messages, orderedEquals(originals));
    expect(before.messages.first.mes, 'selected-a');
  });

  test('negative indices select a candidate and preserve name date unknown and other candidates', () {
    final plan = planner.set(before, [MessageApiPatch(messageId: -1, swipeId: 0,
      message: '', variables: const {'new': [1, true]})], viewSource: source);
    final changed = plan.after.messages.last;
    expect(changed.id, 'msg-c');
    expect(changed.mes, '');
    expect(changed.swipes, ['', 'selected-c']);
    expect(changed.variables, [{'new': [1, true]}, {'v': 1}]);
    expect(changed.swipeInfo, before.messages.last.swipeInfo);
    expect(changed.name, before.messages.last.name);
    expect(changed.createdAt, before.messages.last.createdAt);
    expect(plan.after.chatMetadata, before.chatMetadata);
    expect(identical(plan.after.messages.first, before.messages.first), isTrue);
  });

  test('candidate deletion requires aligned metadata and refuses a deleted selection', () {
    expect(() => planner.set(before, [MessageApiPatch(messageId: 0,
      swipes: const ['kept'], swipeId: 0)], viewSource: source), _fails(MessageApiError.invalid));
    expect(() => planner.set(before, [MessageApiPatch(messageId: 0,
      swipes: const ['kept'], swipesData: const [{}], swipeInfo: const [{}])], viewSource: source),
      _fails(MessageApiError.stale));
    final plan = planner.set(before, [MessageApiPatch(messageId: 0,
      swipes: const ['kept'], swipeId: 0, swipesData: const [{'survivor': true}],
      swipeInfo: const [{'preserved': true}])], viewSource: source);
    expect(plan.after.messages.first.selectedVariables, {'survivor': true});
    expect(plan.after.messages.first.selectedInfo, {'preserved': true});
  });

  test('half-open rotate reorders records without changing stable ids or values', () {
    final plan = planner.rotate(before, viewSource: source, begin: 0, middle: 1, end: 3);
    expect(plan.after.messages.map((record) => record.id), ['msg-b', 'msg-c', 'msg-a']);
    expect(identical(plan.after.messages.last, before.messages.first), isTrue);
    final edited = planner.set(plan.after, [MessageApiPatch(messageId: 0, message: 'index-zero')],
      viewSource: plan.afterViewSource);
    expect(edited.after.messages.first.id, 'msg-b');
    expect(edited.after.messages.first.mes, 'index-zero');
    expect(planner.rotate(before, viewSource: source, begin: 0, middle: 0, end: 3).changed, isFalse);
    expect(() => planner.rotate(before, viewSource: source, begin: 2, middle: 1, end: 3),
      _fails(MessageApiError.invalid));
  });

  test('create system narrator and empty text without assigning external indices as identity', () {
    final plan = planner.create(before, [MessageApiDraft(role: ChatMessageRole.system,
      patch: MessageApiPatch(messageId: 0, message: '', extra: const {'unknown': {'nested': 2}}))],
      viewSource: source, insertBefore: -1, newId: (_) => 'msg-new',
      createdAt: DateTime.utc(2026), userName: 'User', assistantName: 'Assistant');
    final selected = const MessageApiQuery(role: ChatMessageRole.system)
      .select(plan.after, plan.afterViewSource);
    expect(selected.single.messageId, 2);
    expect(selected.single.record.id, 'msg-new');
    expect(selected.single.record.mes, '');
    expect(() => planner.create(before, [MessageApiDraft(role: ChatMessageRole.system,
      patch: MessageApiPatch(messageId: 0, message: ''))], viewSource: source, insertBefore: 0,
      newId: (_) => 'msg-a', createdAt: DateTime.utc(2026), userName: '', assistantName: ''),
      _fails(MessageApiError.invalid));
  });

  test('queries filter closed negative ranges role hidden and narrator with original indices', () {
    final stream = ChatMessageStream(messages: [_record('a'),
      _record('b', hidden: true, info: const {'type': 'narrator'}),
      _record('c', role: ChatMessageRole.user)]);
    final query = MessageApiQuery(range: const MessageApiRange.between(-2, -1),
      role: ChatMessageRole.system, hideState: MessageApiHideState.hidden);
    expect(query.select(stream, _source(stream)).single.messageId, 1);
    expect(const MessageApiRange.single(999).indices(3), isEmpty);
    expect(const MessageApiRange.between(-99, 99).indices(3), [0, 1, 2]);
  });

  test('projection failures and reordered projection reject before any host commit', () {
    projection.reject = true;
    expect(() => planner.delete(before, [0], viewSource: source), _fails(MessageApiError.unavailable));
    projection.reject = false;
    projection.reorder = true;
    expect(() => planner.delete(before, [0], viewSource: source), _fails(MessageApiError.invalid));
    expect(before.messages.length, 3);
  });

  test('no-op equality and empty deletion preserve the original stream', () {
    final plan = planner.set(before, [MessageApiPatch(messageId: 0,
      message: before.messages.first.mes)], viewSource: source);
    expect(plan.changed, isFalse);
    expect(identical(plan.after, before), isTrue);
    expect(planner.delete(before, [], viewSource: source).changed, isFalse);
    expect(() => planner.delete(before, [0, -3], viewSource: source), _fails(MessageApiError.invalid));
  });

  test('batch and candidate limits use the fixed limit classification', () {
    expect(() => planner.set(before, List.generate(257,
      (index) => MessageApiPatch(messageId: index)), viewSource: source), _fails(MessageApiError.limit));
    expect(() => MessageApiPatch(messageId: 0, swipes: List.filled(129, '')),
      _fails(MessageApiError.limit));
    if (ChatMessageRecord.maxSwipes < MessageApiPatch.maxSwipes) {
      final count = ChatMessageRecord.maxSwipes + 1;
      expect(() => planner.set(before, [MessageApiPatch(messageId: 0,
        swipes: List.filled(count, ''))], viewSource: source), _fails(MessageApiError.limit));
    }
  });

  test('all 128 candidates require the real record capacity rather than a UI window', () {
    final swipes = List.generate(128, (index) => 'candidate-$index');
    final patch = MessageApiPatch(messageId: 0, swipes: swipes, swipeId: 127,
      swipesData: List.generate(128, (index) => {'index': index}),
      swipeInfo: List.generate(128, (index) => {'info': index}));
    if (ChatMessageRecord.maxSwipes < 128) {
      // Frozen v16 is not an API backing store. This branch deliberately
      // expects refusal until the owner supplies the full v17 record model.
      expect(() => planner.set(before, [patch], viewSource: source), _fails(MessageApiError.limit));
      return;
    }
    final expanded = planner.set(before, [patch], viewSource: source);
    final record = expanded.after.messages.first;
    expect(record.swipes.length, 128);
    expect(record.mes, 'candidate-127');
    expect(record.selectedVariables, {'index': 127});
    final edited = planner.set(expanded.after, [MessageApiPatch(messageId: 0,
      extra: const {'changed': true})], viewSource: expanded.afterViewSource);
    expect(edited.after.messages.first.swipeInfo[126], {'info': 126});
    expect(edited.after.messages.first.selectedInfo, {'changed': true});
  });
}
