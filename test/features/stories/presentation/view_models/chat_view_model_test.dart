// 验证聊天隔离、草稿保护及备份冻结排空、迟到回调和退役禁写。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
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

final class _ObservedGeneration implements ChatGenerationRepository {
  _ObservedGeneration(this.delegate);

  final MemoryChatGenerationRepository delegate;
  final started = Completer<MemoryChatGeneration>();

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    final result = delegate.generate(
      connection: connection,
      messages: messages,
      sampling: sampling,
    );
    started.complete(result as MemoryChatGeneration);
    return result;
  }
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository sessions;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()..connection = connection;
    transport = MemoryChatGenerationRepository();
    sessions = MemoryChatSessionRepository();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: sessions,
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

  test(
    'continue appends to the selected reply using its prefix in history',
    () async {
      await model.selectCharacter(a);
      expect(model.send('question'), isTrue);
      await tick();
      transport.calls.single.text('A partial reply');
      transport.calls.single.finish();
      await tick();
      await tick();

      expect(model.canContinueLast, isTrue);
      expect(model.continueLast(), isTrue);
      await tick();
      final continuation = transport.calls.last;
      expect(
        continuation.messages,
        contains(
          isA<ChatMessage>().having(
            (message) => message.content,
            'content',
            'A partial reply',
          ),
        ),
      );
      continuation.text(' completed.');
      continuation.finish();
      await tick();
      await tick();
      expect(model.turns.single.assistantText, 'A partial reply completed.');
      expect(model.turns.single.status, ChatTurnStatus.complete);
    },
  );

  test(
    'impersonation streams only to draft and stop keeps no persisted turn',
    () async {
      await model.selectCharacter(a);
      model.setDraft('keep typed text');
      expect(model.canImpersonate, isTrue);
      expect(model.impersonate(), isTrue);
      await tick();
      expect(model.impersonating, isTrue);
      final turnCount = model.turns.length;
      transport.calls.single.text('I will answer');
      await tick();
      expect(model.draft, 'I will answer');
      expect(model.turns.length, turnCount);
      model.stop();
      expect(model.impersonating, isFalse);
      expect(model.turns.length, turnCount);
      expect(await model.flush(), isTrue);
    },
  );

  test(
    'batch visibility saves once and preserves captured turn identity',
    () async {
      await model.selectCharacter(a);
      expect(model.send('question'), isTrue);
      await tick();
      transport.calls.single.text('answer');
      transport.calls.single.finish();
      await tick();
      await tick();
      await model.flush();

      final turn = model.turns.single;
      final user = model.captureMessage(ChatMessagePart.user, turn.id)!;
      final assistant = model.captureMessage(
        ChatMessagePart.assistant,
        turn.id,
      )!;
      final revision = model.currentSession!.revision;
      final saves = sessions.saveAttempts;

      expect(
        await model.applyBatchVisibility([
          user,
          assistant,
        ], ChatMessageVisibility.folded),
        isTrue,
      );
      expect(model.currentSession!.revision, revision + 1);
      expect(sessions.saveAttempts, saves + 1);
      expect(model.turns.single.id, turn.id);
      expect(model.turns.single.userVisibility, ChatMessageVisibility.folded);
      expect(
        model.turns.single.assistantVisibility,
        ChatMessageVisibility.folded,
      );
      expect(
        await model.applyBatchVisibility([user], ChatMessageVisibility.visible),
        isFalse,
      );
    },
  );

  test(
    'backup freeze stops pending acceptance and drain waits for stable save',
    () async {
      await model.selectCharacter(a);
      await model.flush();
      final acceptance = Completer<void>();
      final accepting = Completer<void>();
      sessions.beforeSave = (snapshot) async {
        if (snapshot.turns.isNotEmpty && !accepting.isCompleted) {
          accepting.complete();
          await acceptance.future;
        }
      };
      expect(model.send('pending'), isTrue);
      await accepting.future;
      model.pauseForBackup();
      model.stop();
      expect(model.send('blocked'), isFalse);
      final previousId = model.sessionId;
      await model.newSession();
      expect(model.sessionId, previousId);
      var drained = false;
      final draining = model.drainForBackup().then((_) {
        drained = true;
      });
      expect(drained, isFalse);
      acceptance.complete();
      await draining;
      expect(transport.calls, isEmpty);
      expect(
        sessions.records[previousId]!.turns.single.status,
        ChatTurnStatus.stopped,
      );
      expect(await model.flush(), isFalse);
      await model.resumeAfterBackup();
      expect(await model.flush(), isTrue);
    },
  );

  test(
    'save after acceptance is drained and retired disposal cannot write again',
    () async {
      await model.selectCharacter(a);
      await model.flush();
      final acceptance = Completer<void>();
      final accepting = Completer<void>();
      sessions.beforeSave = (snapshot) async {
        if (snapshot.turns.isNotEmpty && !accepting.isCompleted) {
          accepting.complete();
          await acceptance.future;
        }
      };
      expect(model.send('pending'), isTrue);
      await accepting.future;
      model.stop(); // Installs save-after-acceptance before the freeze.
      model.pauseForBackup();
      final draining = model.drainForBackup();
      acceptance.complete();
      await draining;
      final attemptsAfterDrain = sessions.saveAttempts;
      model.retireAfterRestore();
      await model.resumeAfterBackup();
      expect(model.send('retired'), isFalse);
      expect(await model.flush(), isFalse);
      model.dispose();
      expect(sessions.saveAttempts, attemptsAfterDrain);
      expect(transport.calls, isEmpty);
    },
  );

  test(
    'failed acceptance is surfaced by drain instead of implicitly retried',
    () async {
      await model.selectCharacter(a);
      await model.flush();
      final gate = Completer<void>();
      final started = Completer<void>();
      sessions.beforeSave = (snapshot) async {
        if (snapshot.turns.isNotEmpty && !started.isCompleted) {
          started.complete();
          await gate.future;
        }
      };
      sessions.failSave = true;
      expect(model.send('pending'), isTrue);
      await started.future;
      model.pauseForBackup();
      final draining = model.drainForBackup();
      final failed = expectLater(draining, throwsStateError);
      gate.complete();
      await failed;
      expect(transport.calls, isEmpty);
      expect(model.turns, isEmpty);
      await model.resumeAfterBackup();
      sessions.failSave = false;
      expect(await model.retrySave(), isTrue);
      model.pauseForBackup();
      await model.drainForBackup();
      await model.resumeAfterBackup();
    },
  );

  test(
    'a disposed registered owner still drains its accepted pending save',
    () async {
      await model.selectCharacter(a);
      await model.flush();
      final gate = Completer<void>();
      final started = Completer<void>();
      sessions.beforeSave = (snapshot) async {
        if (!started.isCompleted) {
          started.complete();
          await gate.future;
        }
      };
      final renaming = model.renameSession(model.sessionId!, 'Accepted title');
      await started.future;
      model.dispose();
      model.pauseForBackup();
      var drained = false;
      final draining = model.drainForBackup().then((_) {
        drained = true;
      });
      expect(drained, isFalse);
      gate.complete();
      await renaming;
      await draining;
      expect(sessions.records[model.sessionId]!.customTitle, 'Accepted title');
      model.retireAfterRestore();
      expect(await model.flush(), isFalse);
    },
  );

  test(
    'freeze cancels active streaming and persists a stable stopped reply',
    () async {
      final observed = _ObservedGeneration(transport);
      final other = ChatViewModel(
        connections: connections,
        generation: observed,
        sessions: sessions,
        initialCharacter: a,
      );
      addTearDown(other.dispose);
      await other.ready;
      expect(other.send('streaming'), isTrue);
      final call = await observed.started.future;
      final received = Completer<void>();
      void listener() {
        if (other.turns.single.assistantText == 'partial' &&
            !received.isCompleted) {
          received.complete();
        }
      }

      other.addListener(listener);
      call.text('partial');
      await received.future;
      other.pauseForBackup();
      expect(call.cancellations, greaterThan(0));
      call.text('late');
      call.finish();
      await other.drainForBackup();
      other.removeListener(listener);
      final stable = sessions.records[other.sessionId]!.turns.single;
      expect(stable.assistantText, 'partial');
      expect(stable.status, ChatTurnStatus.stopped);
      expect(other.send('blocked'), isFalse);
      expect(other.regenerateLast(), isFalse);
      other.retireAfterRestore();
      final saves = sessions.saveAttempts;
      other.dispose();
      expect(await other.flush(), isFalse);
      expect(sessions.saveAttempts, saves);
    },
  );

  test(
    'freeze waits for delayed model load without a late acceptance write',
    () async {
      await model.selectCharacter(a);
      await model.flush();
      final loaded = Completer<ModelConnection?>();
      connections.loadBarrier = loaded.future;
      expect(model.send('loading'), isTrue);
      expect(connections.loadAttempts, 1);
      model.pauseForBackup();
      var drained = false;
      final draining = model.drainForBackup().then((_) {
        drained = true;
      });
      expect(drained, isFalse);
      loaded.complete(connection);
      await draining;
      expect(model.turns, isEmpty);
      expect(transport.calls, isEmpty);
      expect(
        sessions.writes.every((snapshot) => snapshot.turns.isEmpty),
        isTrue,
      );
      await model.resumeAfterBackup();
    },
  );

  test(
    'freeze waits for an accepted catalog reload after initial load failure',
    () async {
      final storage = MemoryChatSessionRepository()..failLoad = true;
      final other = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
      );
      addTearDown(other.dispose);
      await other.ready;
      expect(other.loadFailed, isTrue);
      storage.failLoad = false;
      final loaded = Completer<ChatSessionsLoadResult>();
      storage.loadBarrier = loaded.future;
      final reloading = other.loadSessions();
      other.pauseForBackup();
      var drained = false;
      final draining = other.drainForBackup().then((_) {
        drained = true;
      });
      expect(drained, isFalse);
      loaded.complete(ChatSessionsLoadResult(sessions: []));
      await Future.wait([reloading, draining]);
      expect(other.loadFailed, isFalse);
      expect(storage.saveAttempts, 0);
      await other.resumeAfterBackup();
    },
  );

  test(
    'cold loaded replacement selects its initial character only after release',
    () async {
      final loaded = Completer<ChatSessionsLoadResult>();
      final storage = MemoryChatSessionRepository()
        ..loadBarrier = loaded.future;
      final other = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
        initialCharacter: a,
      );
      addTearDown(other.dispose);
      other.pauseForBackup();
      final draining = other.drainForBackup();
      loaded.complete(ChatSessionsLoadResult(sessions: []));
      await draining;
      expect(other.character, isNull);
      expect(storage.saveAttempts, 0);
      await other.resumeAfterBackup();
      expect(other.character, a);
      expect(storage.records.length, 1);
      expect(storage.loadAttempts, 1);
      final saved = storage.saveAttempts;
      await other.resumeAfterBackup();
      expect(storage.saveAttempts, saved);
    },
  );

  test(
    'retirement discards deferred initial selection without a late write',
    () async {
      final loaded = Completer<ChatSessionsLoadResult>();
      final storage = MemoryChatSessionRepository()
        ..loadBarrier = loaded.future;
      final other = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
        initialCharacter: a,
      );
      other.pauseForBackup();
      final draining = other.drainForBackup();
      loaded.complete(ChatSessionsLoadResult(sessions: []));
      await draining;
      other.retireAfterRestore();
      await other.resumeAfterBackup();
      other.dispose();
      expect(storage.saveAttempts, 0);
    },
  );

  test(
    'reasoning notifies without dirtying, saving, or entering next request',
    () async {
      await model.selectCharacter(a);
      expect(model.generatingReasoning, isNull);
      model.send('first');
      await tick();
      await model.flush();
      final revision = model.currentSession!.revision;
      final saves = sessions.saveAttempts;
      final turn = model.turns.single;
      final seen = <String?>[];
      void listener() => seen.add(model.generatingReasoning);
      model.addListener(listener);
      final first = transport.calls.single;
      first.reasoning('private ');
      first.reasoning('thought');
      first.reasoning('');
      await tick();
      expect(seen, ['private ', 'private thought']);
      expect(model.generatingReasoning, 'private thought');
      expect(model.busy, isTrue);
      expect(identical(model.turns.single, turn), isTrue);
      expect(model.turns.single.assistantText, isEmpty);
      expect(model.currentSession!.revision, revision);
      expect(model.currentSession!.dirty, isFalse);
      await model.flush();
      expect(sessions.saveAttempts, saves);
      first.text('answer');
      first.finish();
      await tick();
      expect(model.generatingReasoning, isNull);
      expect(seen.last, isNull);
      model.removeListener(listener);
      await model.flush();
      expect(
        sessions.records[model.sessionId]!.turns.single.assistantText,
        'answer',
      );
      model.send('second');
      await tick();
      expect(model.generatingReasoning, isNull);
      expect(
        transport.calls.last.messages.map((message) => message.content).skip(2),
        ['Hello A', 'first', 'answer', 'second'],
      );
    },
  );

  test(
    'completion, failure, truncation and stop clear live reasoning',
    () async {
      for (final ending in [
        'stop',
        'complete',
        'failure',
        'length',
        'filter',
        'empty',
        'eof',
      ]) {
        await model.newSession(a);
        model.send('question');
        await tick();
        final call = transport.calls.last;
        call.reasoning('private');
        if (ending == 'complete' || ending == 'length' || ending == 'filter') {
          call.text('answer');
        }
        await tick();
        expect(model.generatingReasoning, 'private');
        final seen = <String?>[];
        void listener() => seen.add(model.generatingReasoning);
        model.addListener(listener);
        switch (ending) {
          case 'stop':
            model.stop();
          case 'complete':
          case 'empty':
            call.finish();
          case 'failure':
            call.fail(const ChatFailure(ChatFailureKind.timeout));
          case 'length':
            call.finish(ChatFinishReason.length);
          case 'filter':
            call.finish(ChatFinishReason.contentFilter);
          case 'eof':
            await call.controller.close();
        }
        await tick();
        expect(model.generatingReasoning, isNull);
        expect(model.busy, isFalse);
        expect(seen.last, isNull);
        model.removeListener(listener);
        if (ending == 'empty') {
          expect(model.failure, ChatFailureKind.emptyResponse);
        }
      }
    },
  );

  test('switch, retry and new generation isolate late reasoning', () async {
    await model.selectCharacter(a);
    model.send('first');
    await tick();
    final oldSession = model.sessionId!;
    final old = transport.calls.single;
    old.reasoning('old private');
    await tick();
    expect(model.generatingReasoning, 'old private');
    await model.newSession(a);
    expect(model.generatingReasoning, isNull);
    model.send('second');
    await tick();
    old.reasoning('late');
    old.finish();
    await tick();
    expect(model.generatingReasoning, isNull);
    final current = transport.calls.last;
    current.reasoning('current private');
    await tick();
    expect(model.generatingReasoning, 'current private');
    current.fail(const ChatFailure(ChatFailureKind.timeout));
    await tick();
    expect(model.generatingReasoning, isNull);
    expect(model.retryLast(), isTrue);
    expect(model.generatingReasoning, isNull);
    await tick();
    current.reasoning('late retry');
    transport.calls.last.reasoning('retry private');
    await tick();
    expect(model.generatingReasoning, 'retry private');
    model.openSession(oldSession);
    expect(model.generatingReasoning, isNull);
    expect(model.busy, isFalse);
    expect(model.turns.single.assistantText, isEmpty);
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
    expect(first.messages.map((m) => m.content).skip(2), ['Hello A', 'first']);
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
    expect(transport.calls.last.messages.map((m) => m.content).skip(2), [
      'Hello A',
      'first',
      '分段',
      'second',
    ]);
    expect(connections.saveAttempts, 0);
    expect(connections.fetchAttempts, 0);
    expect(connections.loadAttempts, 2);
  });

  test(
    'request carries card examples, depth note and closing instructions',
    () async {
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
        (ChatMessageRole.system, 'Speak as P.'),
        (ChatMessageRole.system, '[示例对话]\nP: sample'),
        (ChatMessageRole.system, '[开始新的对话]'),
        (ChatMessageRole.assistant, 'Hello P'),
        (ChatMessageRole.system, 'Rain.'),
        (ChatMessageRole.user, 'first'),
        (ChatMessageRole.system, 'One paragraph.'),
      ]);
      // Injected notes are request-only; the stored turn keeps the raw prompt.
      expect(model.turns.single.userText, 'first');
    },
  );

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
      expect(transport.calls.last.messages.map((m) => m.content).skip(2), [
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
    expect(transport.calls.last.messages.map((m) => m.content).skip(2), [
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
      expect(transport.calls.last.messages.map((m) => m.content).skip(2), [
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
      call.reasoning('private');
      await tick();
      expect(other.generatingReasoning, 'private');
      other.dispose();
      expect(other.generatingReasoning, isNull);
      final before = notifications;
      call.reasoning('late private');
      call.text('late');
      call.finish();
      await tick();
      expect(call.cancellations, greaterThan(0));
      expect(notifications, before);
    },
  );
}
