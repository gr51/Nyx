// 验证成功回复完成 serial 按会话隔离且只接受有效 complete attempt。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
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

/// 投影重建后回合对象不再复用实例，按内容确认回滚结果。
void _expectRestoredTurn(ChatTurn actual, ChatTurn expected) {
  expect(actual.id, expected.id);
  expect(actual.userText, expected.userText);
  expect(actual.selectedReply, expected.selectedReply);
  expect(actual.replies, expected.replies);
  expect(actual.assistantText, expected.assistantText);
  expect(actual.status, expected.status);
  expect(actual.failure, expected.failure);
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository storage;
  late ChatViewModel model;

  setUp(() async {
    connections = MemoryModelConnectionRepository()
      ..connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: '',
        modelId: 'model',
      );
    transport = MemoryChatGenerationRepository();
    storage = MemoryChatSessionRepository();
    final first = storageSnapshot();
    final second = storageSnapshot(id: 'session-synthetic-2');
    storage.records[first.id] = first;
    storage.records[second.id] = second;
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: storageCharacter(),
    );
    await model.ready;
    await model.flush();
  });

  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  test('successful consecutive regenerations increment for the same turn', () async {
    final turnId = model.turns.single.id;
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);

    for (var expectedSerial = 1; expectedSerial <= 2; expectedSerial++) {
      expect(model.regenerateLast(), isTrue);
      await _tick();
      transport.calls.last
        ..text('successful alternative $expectedSerial')
        ..finish();
      await _tick();
      expect(model.completedReplySerial, expectedSerial);
      expect(model.completedReplyTurnId, turnId);
      expect(model.turns.single.id, turnId);
      expect(model.turns.single.status, ChatTurnStatus.complete);
    }
  });

  test('empty failed regeneration restoring old complete does not emit', () async {
    final original = model.turns.single;
    model.regenerateLast();
    await _tick();
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();

    _expectRestoredTurn(model.turns.single, original);
    expect(model.turns.single.status, ChatTurnStatus.complete);
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);
  });

  test('stop and late completion do not emit', () async {
    final original = model.turns.single;
    model.regenerateLast();
    await _tick();
    final generation = transport.calls.single;
    model.stop();
    generation
      ..text('late reply')
      ..finish();
    await _tick();

    _expectRestoredTurn(model.turns.single, original);
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);
  });

  test('switching sessions hides old events and stale callbacks cannot emit', () async {
    final firstId = model.sessionId!;
    final targetId = model.sessions
        .singleWhere((session) => session.id != firstId)
        .id;
    expect(targetId, isNot(firstId));
    model.regenerateLast();
    await _tick();
    final generation = transport.calls.single;
    model.openSession(targetId);
    expect(model.sessionId, targetId);
    expect(model.sessionId, isNot(firstId));
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);

    generation
      ..text('late after switch')
      ..finish();
    await _tick();
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);

    model.openSession(firstId);
    expect(model.sessionId, firstId);
    expect(model.sessionId, isNot(targetId));
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);
  });

  test('selecting a stored alternative does not emit', () {
    final session = model.currentSession!;
    final current = session.turns.single;
    session.updateTurn(current.id, (_) => ChatTurn.withReplies(
      id: current.id,
      userText: current.userText,
      selectedReply: 0,
      // 候选数量变化必须显式给出身份。
      assistantCandidateIds: [
        ...current.assistantCandidateIds,
        'candidate-stored-b',
      ],
      replies: const [
        ChatReply(text: 'candidate a', status: ChatTurnStatus.complete),
        ChatReply(text: 'candidate b', status: ChatTurnStatus.complete),
      ],
    ));

    expect(model.selectReply(session.turns.single.id, 1), isTrue);
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);
  });

  test('loading records and changing settings do not emit', () async {
    final token = model.captureSettings()!;
    expect(
      await model.setSamplingOverrides(
        token,
        ChatSamplingOverrides(const {ChatSamplingField.temperature: 0.4}),
        expected: const ChatSamplingOverrides.empty(),
      ),
      isTrue,
    );
    await _tick();
    expect(model.completedReplySerial, 0);
    expect(model.completedReplyTurnId, isNull);

    final cold = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
    );
    await cold.ready;
    expect(cold.completedReplySerial, 0);
    expect(cold.completedReplyTurnId, isNull);
    cold.dispose();
    await cold.flush();
  });
}
