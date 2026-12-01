// 验证重新生成的保存闸门、草稿隔离、空回复回滚以及切换删除的过期保护。
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_message_edit.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

Future<void> _tick() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// 消息流投影会为同一内容重建对象，身份断言改用逐字段与值相等。
void _expectSameTurn(ChatTurn actual, ChatTurn expected) {
  expect(actual.id, expected.id);
  expect(actual.userText, expected.userText);
  expect(actual.selectedReply, expected.selectedReply);
  expect(actual.replies, expected.replies);
  expect(actual.assistantText, expected.assistantText);
  expect(actual.status, expected.status);
  expect(actual.failure, expected.failure);
  expect(actual.userVisibility, expected.userVisibility);
  expect(actual.assistantVisibility, expected.assistantVisibility);
  expect(actual.routing, expected.routing);
  expect(actual.resourcePins, expected.resourcePins);
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository storage;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()..connection = const ModelConnection(
      baseUrl: 'https://example.invalid/v1', apiKey: '', modelId: 'model');
    transport = MemoryChatGenerationRepository();
    storage = MemoryChatSessionRepository();
    final snapshot = storageSnapshot();
    storage.records[snapshot.id] = snapshot;
    model = ChatViewModel(connections: connections, generation: transport,
      sessions: storage, initialCharacter: storageCharacter());
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  void alternatives({int selected = 0, int count = 3}) {
    final session = model.currentSession!;
    session.updateTurn(session.turns.single.id, (turn) => ChatTurn.withReplies(id: turn.id,
      userText: session.turns.single.userText, selectedReply: selected,
      // 候选数量变化必须携带显式身份，沿用原候选并补齐其余槽位。
      assistantCandidateIds: [
        turn.assistantCandidateIds.first,
        for (var i = 1; i < count; i++) 'candidate-alternative-$i',
      ],
      replies: [
        for (var i = 0; i < count; i++) ChatReply(text: 'reply-$i', status: ChatTurnStatus.complete),
      ]));
  }

  test('regenerate enters busy synchronously and persists before any request', () async {
    final session = model.currentSession!;
    final before = session.turns.single;
    final draft = model.draft;
    final revision = session.draftRevision;
    final serial = model.acceptedTurnSerial;
    final gate = Completer<void>();
    storage.saveBarrier = gate.future;
    expect(model.canRegenerate, isTrue);
    expect(model.regenerateLast(), isTrue);
    expect(model.busy, isTrue);
    expect(model.regenerateLast(), isFalse);
    await _tick();
    expect(transport.calls, isEmpty);
    final pending = storage.writes.last.turns.single;
    expect(pending.replies, hasLength(2));
    expect(pending.selectedReply, 1);
    expect(pending.status, ChatTurnStatus.generating);
    storage.saveBarrier = null;
    gate.complete();
    await _tick();
    expect(transport.calls, hasLength(1));
    expect(transport.calls.single.messages.last.content, before.userText);
    expect(transport.calls.single.messages.any((message) => message.content == before.assistantText), isFalse);
    transport.calls.single.text('alternative');
    transport.calls.single.finish();
    await _tick();
    expect(model.turns.single.replies.first.text, before.assistantText);
    expect(model.turns.single.assistantText, 'alternative');
    expect(model.turns.single.status, ChatTurnStatus.complete);
    expect(model.draft, draft);
    expect(session.draftRevision, revision);
    expect(session.restoredTurnId, isNull);
    expect(model.acceptedTurnSerial, serial);
  });

  test('rejected acceptance restores the exact turn, selection and draft fields', () async {
    alternatives(selected: 1);
    final session = model.currentSession!;
    final before = session.turns.single;
    final timing = session.worldbookTiming;
    final cursors = session.routingCursors;
    final revision = session.draftRevision;
    storage.failSave = true;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(model.busy, isFalse);
    expect(transport.calls, isEmpty);
    _expectSameTurn(model.turns.single, before);
    expect(session.routingCursors, same(cursors));
    expect(session.worldbookTiming, same(timing));
    expect(session.draftRevision, revision);
    expect(session.draft, '未发送草稿');
    storage.failSave = false;
  });

  for (final stop in [false, true]) {
    test('empty appended ${stop ? 'stop' : 'failure'} restores original selection', () async {
      alternatives(selected: 0);
      final before = model.turns.single;
      final revision = model.currentSession!.draftRevision;
      model.regenerateLast();
      await _tick();
      if (stop) {
        model.stop();
      } else {
        transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
      }
      await _tick();
      _expectSameTurn(model.turns.single, before);
      expect(model.turns.single.selectedReply, 0);
      expect(model.draft, '未发送草稿');
      expect(model.currentSession!.draftRevision, revision);
      if (!stop) {
        expect(model.failure, ChatFailureKind.timeout);
      }
    });
  }

  test('partial failure stays selected and retry replaces it without appending', () async {
    model.regenerateLast();
    await _tick();
    transport.calls.single.text('partial');
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();
    expect(model.turns.single.replies, hasLength(2));
    expect(model.retryableTurn!.selectedReply, 1);
    final first = model.turns.single.replies.first;
    expect(model.retryLast(), isTrue);
    await _tick();
    expect(model.turns.single.replies, hasLength(2));
    expect(model.turns.single.replies.first, equals(first));
    expect(model.turns.single.selectedReply, 1);
    transport.calls.last.text('retry done');
    transport.calls.last.finish();
    await _tick();
    expect(model.turns.single.assistantText, 'retry done');
  });

  test('partial stop and truncation preserve their alternative and retryability', () async {
    model.regenerateLast();
    await _tick();
    transport.calls.last.text('partial');
    await _tick();
    model.stop();
    expect(model.retryableTurn!.status, ChatTurnStatus.stopped);
    expect(model.turns.single.replies, hasLength(2));
    model.regenerateLast();
    await _tick();
    transport.calls.last.text('truncated');
    transport.calls.last.finish(ChatFinishReason.length);
    await _tick();
    expect(model.retryableTurn!.status, ChatTurnStatus.truncated);
    expect(model.turns.single.replies, hasLength(3));
  });

  test('empty in-place regeneration preserves the slot and every draft field', () async {
    final session = model.currentSession!;
    final id = session.turns.single.id;
    session.updateTurn(session.turns.single.id, (_) => ChatTurn(id: id, userText: 'saved',
      status: ChatTurnStatus.failed, failure: ChatFailureKind.timeout));
    session.draft = 'saved';
    session.restoredTurnId = id;
    final revision = session.draftRevision;
    model.regenerateLast();
    await _tick();
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.request));
    await _tick();
    expect(model.turns.single.replies, hasLength(1));
    expect(model.turns.single.failure, ChatFailureKind.request);
    expect(session.draft, 'saved');
    expect(session.restoredTurnId, id);
    expect(session.draftRevision, revision);
  });

  test('stop during acceptance prevents late request and persists the restored list', () async {
    final before = model.turns.single;
    final gate = Completer<void>();
    storage.saveBarrier = gate.future;
    model.regenerateLast();
    await _tick();
    model.stop();
    _expectSameTurn(model.turns.single, before);
    storage.saveBarrier = null;
    gate.complete();
    await _tick();
    await model.flush();
    expect(transport.calls, isEmpty);
    expect(storage.records[model.sessionId]!.turns.single.replies, hasLength(1));
  });

  test('successful regeneration releases the restored draft v16 kept while generating', () async {
    final session = model.currentSession!;
    final id = session.turns.single.id;
    session.updateTurn(session.turns.single.id, (_) => ChatTurn(id: id, userText: 'saved',
      status: ChatTurnStatus.stopped, failure: ChatFailureKind.interrupted));
    session.draft = 'saved';
    session.restoredTurnId = id;
    final revision = session.draftRevision;
    storage.beforeSave = (snapshot) async {
      ChatSessionMapper.encodeBytes(snapshot);
    };
    expect(model.regenerateLast(), isTrue);
    await _tick();
    // Only v16 can store the marker next to a reply that is still generating.
    final pending = storage.writes.last;
    expect(pending.turns.single.status, ChatTurnStatus.generating);
    expect(pending.restoredTurnId, id);
    expect(session.draft, 'saved');
    expect(session.draftRevision, revision);
    expect(() => ChatSessionMapper.decode(ChatSessionMapper.encodeBytes(pending),
      fileId: pending.id), returnsNormally);
    transport.calls.single
      ..text('complete alternative')
      ..finish();
    await _tick();
    await model.flush();
    expect(session.draft, isEmpty);
    expect(session.draftRevision, revision + 1);
    expect(session.restoredTurnId, isNull);
    final saved = storage.records[session.id]!;
    expect(saved.turns.single.status, ChatTurnStatus.complete);
    expect(saved.draft, isEmpty);
    expect(saved.restoredTurnId, isNull);
  });

  test('successful regeneration keeps a draft typed after the restore', () async {
    final session = model.currentSession!;
    final id = session.turns.single.id;
    session.updateTurn(session.turns.single.id, (_) => ChatTurn(id: id, userText: 'saved',
      status: ChatTurnStatus.stopped, failure: ChatFailureKind.interrupted));
    session.draft = 'saved';
    session.restoredTurnId = id;
    model.setDraft('saved and more');
    final revision = session.draftRevision;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    transport.calls.single
      ..text('complete alternative')
      ..finish();
    await _tick();
    expect(model.draft, 'saved and more');
    expect(session.draftRevision, revision);
    expect(session.restoredTurnId, isNull);
  });

  test('queued regeneration cannot move to an earlier turn after a stopped send rolls back', () async {
    final original = model.turns.single;
    final gate = Completer<void>();
    storage.saveBarrier = gate.future;
    expect(model.send('next question'), isTrue);
    await _tick();
    expect(model.turns, hasLength(2));
    model.stop();
    expect(model.regenerateLast(), isTrue);
    storage.failSave = true;
    storage.saveBarrier = null;
    gate.complete();
    await _tick();
    expect(model.busy, isFalse);
    _expectSameTurn(model.turns.single, original);
    expect(transport.calls, isEmpty);
    storage.failSave = false;
  });

  test('switch and delete persist immediately and invalidate captured message targets', () async {
    alternatives();
    final id = model.turns.single.id;
    final stale = model.captureMessage(ChatMessagePart.assistant, id)!;
    expect(model.canSelectReply(id), isTrue);
    expect(model.selectReply(id, -1), isFalse);
    expect(model.selectReply(id, 3), isFalse);
    expect(model.selectReply(id, 0), isFalse);
    expect(model.selectReply(id, 1), isTrue);
    expect(model.isMessageCurrent(stale), isFalse);
    expect(model.deleteReply(stale), isFalse);
    await _tick();
    expect(storage.records[model.sessionId]!.turns.single.selectedReply, 1);
    final target = model.captureMessage(ChatMessagePart.assistant, id)!;
    expect(model.deleteReply(target), isTrue);
    expect(model.turns.single.assistantText, 'reply-2');
    expect(model.turns.single.selectedReply, 1);
    expect(model.deleteReply(target), isFalse);
    expect(model.deleteReply(model.captureMessage(ChatMessagePart.assistant, id)!), isTrue);
    expect(model.turns.single.selectedReply, 0);
    expect(model.canSelectReply(id), isFalse);
    expect(model.canDeleteReply(model.captureMessage(ChatMessagePart.assistant, id)!), isFalse);
    await _tick();
    expect(storage.records[model.sessionId]!.turns.single.replies, hasLength(1));
  });

  test('switch updates reply failure banner and retryable selection', () {
    alternatives();
    final session = model.currentSession!;
    session.updateTurn(session.turns.single.id, (turn) => turn.replaceReply(ChatReply(text: 'partial',
      status: ChatTurnStatus.failed, failure: ChatFailureKind.timeout), 1));
    expect(model.selectReply(session.turns.single.id, 1), isTrue);
    expect(model.failure, ChatFailureKind.timeout);
    expect(model.retryableTurn, isNotNull);
    expect(model.selectReply(session.turns.single.id, 0), isTrue);
    expect(model.failure, isNull);
    expect(model.retryableTurn, isNull);
  });

  test('switch clears failure from a discarded empty regeneration', () async {
    alternatives();
    model.regenerateLast();
    await _tick();
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();
    expect(model.failure, ChatFailureKind.timeout);
    expect(model.turns.single.replies, hasLength(3));
    expect(model.selectReply(model.turns.single.id, 1), isTrue);
    expect(model.failure, isNull);
  });

  test('full list refuses append but permits regenerating an empty selected slot', () async {
    alternatives(count: ChatTurn.maxReplies);
    expect(model.canRegenerate, isFalse);
    expect(model.regenerateLast(), isFalse);
    final session = model.currentSession!;
    session.updateTurn(session.turns.single.id, (turn) => turn.replaceReply(ChatReply(status: ChatTurnStatus.stopped)));
    expect(model.canRegenerate, isTrue);
    model.regenerateLast();
    await _tick();
    expect(model.turns.single.replies, hasLength(16));
    model.stop();
  });

  test('earlier turns and hidden or deleted tail messages restrict operations', () {
    alternatives();
    final session = model.currentSession!;
    final earlier = session.turns.single;
    session.appendTurn(const ChatTurn(id: 'turn-tail', userText: 'next',
      assistantText: 'tail', status: ChatTurnStatus.complete));
    expect(model.canSelectReply(earlier.id), isFalse);
    expect(model.deleteReply(model.captureMessage(ChatMessagePart.assistant, earlier.id)!), isFalse);
    session.updateTurn(session.turns.last.id, (turn) => turn.withVisibility(user: ChatMessageVisibility.hidden));
    expect(model.canRegenerate, isFalse);
    session.updateTurn(session.turns.last.id, (turn) => turn.withVisibility(assistant: ChatMessageVisibility.deleted));
    expect(model.canRegenerate, isFalse);
    expect(model.canSelectReply('turn-tail'), isFalse);
    expect(session.turns.first.id, earlier.id);
    expect(session.turns.first.replies, earlier.replies);
  });

  test('assistant edit changes only selected alternative and tombstone collapses all', () async {
    alternatives(selected: 1);
    final id = model.turns.single.id;
    final edit = model.captureMessageEdit(ChatMessagePart.assistant, id)!;
    expect(await model.saveMessageEdit(edit, 'edited'), ChatMessageEditResult.saved);
    expect(model.turns.single.replies.map((reply) => reply.text), ['reply-0', 'edited', 'reply-2']);
    expect(model.setMessageVisibility(model.captureMessage(ChatMessagePart.assistant, id)!,
      ChatMessageVisibility.deleted), isTrue);
    expect(model.turns.single.replies, hasLength(1));
    expect(model.turns.single.assistantText, isEmpty);
  });

  test('regenerate uses current sampling and model while retry freezes the reply', () async {
    final session = model.currentSession!;
    final initial = session.samplingOverrides;
    await model.setSamplingOverrides(model.captureSettings()!,
      ChatSamplingOverrides({ChatSamplingField.maxTokens: 100}), expected: initial);
    connections.connection = const ModelConnection(baseUrl: 'https://example.invalid/v1',
      apiKey: '', modelId: 'new-model');
    model.regenerateLast();
    await _tick();
    expect(transport.calls.last.connection.modelId, 'new-model');
    expect(transport.calls.last.sampling.maxTokens, 100);
    transport.calls.last.text('partial');
    await _tick();
    model.stop();
    await model.setSamplingOverrides(model.captureSettings()!,
      ChatSamplingOverrides({ChatSamplingField.maxTokens: 200}), expected: session.samplingOverrides);
    expect(model.retryLast(), isTrue);
    await _tick();
    expect(transport.calls.last.sampling.maxTokens, 100);
    model.stop();
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(transport.calls.last.sampling.maxTokens, 200);
    model.stop();
  });
}
