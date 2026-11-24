// 验证发送、停止和重试在本地保存边界下的角色隔离及草稿保护。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const a = CharacterCard(
  id: 'a',
  name: 'A',
  description: 'A description',
  personality: 'A personality',
  scenario: 'A scenario',
  tags: [],
  openingMessage: 'Hello {{char}}',
);
const b = CharacterCard(
  id: 'b',
  name: 'B',
  description: 'B description',
  tags: [],
  openingMessage: 'Hello B',
);
const connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'test-model',
);
Future<void> tick() => Future<void>.delayed(Duration.zero);

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()..connection = connection;
    transport = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: MemoryChatSessionRepository(),
    );
    await model.ready;
  });
  tearDown(() async {
    model.dispose();
    await transport.dispose();
  });

  test('no startup reads or calls, no submission until explicit selection', () {
    model.setDraft('hello');
    expect(model.send('hello'), isFalse);
    model.selectCharacter(a);
    expect(model.opening, 'Hello A');
    expect(connections.loadAttempts, 0);
    expect(transport.calls, isEmpty);
  });

  test('single accepted send snapshots context, stable turn, only completed history', () async {
    model.selectCharacter(a);
    model.setDraft('first');
    expect(model.send('first'), isTrue);
    expect(model.busy, isTrue);
    expect(model.send('first'), isFalse);
    await tick();
    expect(model.draft, '');
    final id = model.turns.single.id;
    final first = transport.calls.single;
    expect(first.connection.baseUrl, connection.baseUrl);
    expect(first.connection.apiKey, connection.apiKey);
    expect(first.connection.modelId, connection.modelId);
    expect(first.messages.first.content, contains('A personality'));
    expect(first.messages.first.content, contains('A scenario'));
    expect(first.messages.map((m) => m.content).skip(1), ['Hello A', 'first']);
    first.text('分');
    await tick();
    first.text('段');
    await tick();
    expect(model.turns.single.id, id);
    expect(model.turns.single.assistantText, '分段');
    first.finish();
    await tick();
    expect(model.turns.single.status, ChatTurnStatus.complete);
    expect(model.busy, isFalse);
    model.setDraft('second');
    model.send('second');
    await tick();
    expect(transport.calls.last.messages.map((m) => m.content).skip(1), [
      'Hello A',
      'first',
      '分段',
      'second',
    ]);
    expect(connections.saveAttempts, 0);
    expect(connections.fetchAttempts, 0);
    expect(connections.loadAttempts, 2);
  });

  test('request carries card examples, depth note and closing instructions', () async {
    model.selectCharacter(
      const CharacterCard(
        id: 'prompted',
        name: 'P',
        description: '',
        tags: [],
        openingMessage: 'Hello {{char}}',
        systemPrompt: 'Speak as {{char}}.',
        messageExample: '<START>\n{{char}}: sample',
        postHistoryInstructions: 'One paragraph.',
        depthPrompt: CharacterDepthPrompt(prompt: 'Rain.', depth: 1),
      ),
    );
    model.send('first');
    await tick();
    expect(transport.calls.single.messages.map((m) => (m.role, m.content)), [
      (ChatMessageRole.system, 'Speak as P.\n\n角色：P'),
      (ChatMessageRole.system, '[示例对话]\nP: sample'),
      (ChatMessageRole.system, '[开始新的对话]'),
      (ChatMessageRole.assistant, 'Hello P'),
      (ChatMessageRole.system, 'Rain.'),
      (ChatMessageRole.user, 'first'),
      (ChatMessageRole.system, 'One paragraph.'),
    ]);
    // Injected notes are request-only; the stored turn keeps the raw prompt.
    expect(model.turns.single.userText, 'first');
  });

  test(
    'missing or unreadable connection leaves draft and makes no turn/request',
    () async {
      model.selectCharacter(a);
      model.setDraft('retain');
      connections.connection = null;
      model.send('retain');
      await tick();
      expect(model.failure, ChatFailureKind.notConfigured);
      expect(model.draft, 'retain');
      expect(model.turns, isEmpty);
      connections.failLoad = true;
      model.send('retain');
      await tick();
      expect(model.failure, ChatFailureKind.connectionLoad);
      expect(model.draft, 'retain');
      expect(transport.calls, isEmpty);
      connections.failLoad = false;
      connections.connection = connection;
      model.send('retain');
      await tick();
      expect(transport.calls, hasLength(1));
    },
  );

  test(
    'stop while loading ignores late load and cannot clear new busy',
    () async {
      final barrier = Completer<ModelConnection?>();
      connections.loadBarrier = barrier.future;
      model.selectCharacter(a);
      model.setDraft('a');
      model.send('a');
      model.stop();
      expect(model.draft, 'a');
      connections.loadBarrier = null;
      model.send('a');
      await tick();
      barrier.complete(connection);
      await tick();
      expect(transport.calls, hasLength(1));
      expect(model.busy, isTrue);
    },
  );

  test(
    'error restores input and retry reuses turn without duplicate user message',
    () async {
      model.selectCharacter(a);
      model.setDraft('retry me');
      model.send('retry me');
      await tick();
      final first = transport.calls.single;
      first.text('partial');
      first.fail(const ChatFailure(ChatFailureKind.authentication));
      await tick();
      final id = model.turns.single.id;
      expect(model.draft, 'retry me');
      expect(model.turns.single.assistantText, 'partial');
      expect(model.failure, ChatFailureKind.authentication);
      // Pressing send on an untouched recovered draft is also a retry.
      model.send(model.draft);
      await tick();
      expect(model.turns, hasLength(1));
      expect(model.turns.single.id, id);
      expect(model.turns.single.assistantText, '');
      expect(model.draft, '');
      expect(transport.calls.last.messages.map((m) => m.content).skip(1), [
        'Hello A',
        'retry me',
      ]);
      transport.calls.last.text('done');
      transport.calls.last.finish();
      await tick();
      expect(model.retryableTurn, isNull);
    },
  );

  test('new draft survives failure and retry, changed-away-and-back also protected', () async {
    model.selectCharacter(a);
    model.setDraft('original');
    model.send('original');
    await tick();
    model.setDraft('new');
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await tick();
    expect(model.draft, 'new');
    model.retryLast();
    await tick();
    expect(model.draft, 'new');
    model.setDraft('');
    transport.calls.last.fail(const ChatFailure(ChatFailureKind.request));
    await tick();
    expect(model.draft, '');
  });

  test('stop cancels, preserves partial and filters late results and incomplete history', () async {
    model.selectCharacter(a);
    model.setDraft('old');
    model.send('old');
    await tick();
    final old = transport.calls.single;
    old.text('partial');
    await tick();
    model.stop();
    expect(old.cancellations, greaterThan(0));
    expect(model.turns.single.status, ChatTurnStatus.stopped);
    expect(model.draft, 'old');
    model.setDraft('new');
    model.send('new');
    await tick();
    old.text('late');
    old.finish();
    await tick();
    expect(model.turns.first.assistantText, 'partial');
    expect(model.busy, isTrue);
    expect(transport.calls.last.messages.map((m) => m.content).skip(1), [
      'Hello A',
      'new',
    ]);
  });

  test(
    'switching roles isolates histories and drafts; same selection is inert',
    () async {
      model.selectCharacter(a);
      model.setDraft('A draft');
      model.send('A draft');
      await tick();
      final old = transport.calls.single;
      model.selectCharacter(a);
      expect(model.busy, isTrue);
      model.selectCharacter(b);
      expect(model.draft, '');
      expect(model.busy, isFalse);
      model.setDraft('B draft');
      model.send('B draft');
      await tick();
      old.text('late');
      await tick();
      expect(
        transport.calls.last.messages.first.content,
        isNot(contains('A description')),
      );
      expect(transport.calls.last.messages.map((m) => m.content).skip(1), [
        'Hello B',
        'B draft',
      ]);
      transport.calls.last.text('B reply');
      transport.calls.last.finish();
      await tick();
      model.setDraft('B unsent');
      model.selectCharacter(a);
      expect(model.draft, 'A draft');
      expect(model.turns.single.assistantText, '');
      expect(model.turns.single.status, ChatTurnStatus.stopped);
      model.selectCharacter(b);
      expect(model.draft, 'B unsent');
      expect(model.turns.single.assistantText, 'B reply');
    },
  );

  test(
    'truncated, empty and unexpected EOF are not normal completed history',
    () async {
      model.selectCharacter(a);
      model.setDraft('long');
      model.send('long');
      await tick();
      transport.calls.last.text('cut');
      transport.calls.last.finish(ChatFinishReason.length);
      await tick();
      expect(model.turns.single.status, ChatTurnStatus.truncated);
      expect(model.failure, ChatFailureKind.length);
      model.retryLast();
      await tick();
      transport.calls.last.finish();
      await tick();
      expect(model.failure, ChatFailureKind.emptyResponse);
      model.retryLast();
      await tick();
      await transport.calls.last.controller.close();
      await tick();
      expect(model.failure, ChatFailureKind.interrupted);
    },
  );

  test(
    'dispose cancels and ignores delayed network or storage events',
    () async {
      final other = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: MemoryChatSessionRepository(),
        initialCharacter: a,
      );
      await other.ready;
      var notifications = 0;
      other.addListener(() => notifications++);
      other.setDraft('bye');
      other.send('bye');
      await tick();
      final call = transport.calls.single;
      other.dispose();
      final before = notifications;
      call.text('late');
      call.finish();
      await tick();
      expect(call.cancellations, greaterThan(0));
      expect(notifications, before);
    },
  );
}
