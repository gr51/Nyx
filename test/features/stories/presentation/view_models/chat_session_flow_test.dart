// 验证会话冷启动、多会话隔离、发送前保存屏障及只保存不重发的恢复流程。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_character_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _a = CharacterCard(
  id: 'a',
  name: 'A',
  description: 'A context',
  tags: [],
  openingMessage: 'Hello {{char}}',
);
const _b = CharacterCard(
  id: 'b',
  name: 'B',
  description: 'B context',
  tags: [],
  openingMessage: 'Hello B',
);
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'synthetic-model',
);
Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  late MemoryChatSessionRepository storage;
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late ChatViewModel model;

  setUp(() async {
    storage = MemoryChatSessionRepository();
    connections = MemoryModelConnectionRepository()..connection = _connection;
    transport = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
    );
    await model.ready;
  });
  tearDown(() async {
    model.dispose();
    await transport.dispose();
  });

  test('removed library card cannot create but existing history remains readable', () async {
    final local = _a.withSource(TestCharacterSource.imported);
    final characters = MemoryCharacterRepository()..cards[local.id] = local;
    characters.removed.add(local.id);
    final guarded = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await guarded.ready;
    await guarded.newSession(local);
    expect(guarded.sessions, isEmpty);
    expect(guarded.characterSelectionError, isNotNull);
    guarded.dispose();

    final old = ChatSession(local, id: 'session-old', now: DateTime.utc(2026));
    storage.records[old.id] = old.snapshot();
    final restored = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await restored.ready;
    restored.openSession(old.id);
    expect(restored.character!.id, local.id);
    await restored.newSession();
    expect(restored.sessions, hasLength(1));
    expect(restored.sessionId, old.id);
    restored.dispose();
  });

  test('late admission cannot replace a newer selection and uses latest card', () async {
    final local = _a.withSource(TestCharacterSource.imported);
    final characters = MemoryCharacterRepository()..cards[local.id] = local;
    final gate = Completer<void>();
    characters.admissionGate = gate.future;
    final guarded = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await guarded.ready;
    final pending = guarded.selectCharacter(local);
    await guarded.selectCharacter(_b);
    gate.complete();
    await pending;
    expect(guarded.character!.id, _b.id);
    expect(guarded.sessions, hasLength(1));
    final updated = CharacterCard(id: local.id, name: 'Updated', description: '',
        tags: const [], openingMessage: 'new', source: TestCharacterSource.imported);
    characters.cards[local.id] = updated;
    await guarded.newSession(local);
    expect(guarded.character!.name, 'Updated');
    guarded.dispose();
  });

  test('importing new history requires available character and latest card', () async {
    final local = _a.withSource(TestCharacterSource.imported);
    final characters = MemoryCharacterRepository()..cards[local.id] = local;
    final old = ChatSession(local, id: 'session-source', now: DateTime.utc(2026));
    storage.records[old.id] = old.snapshot();
    final guarded = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await guarded.ready;
    guarded.openSession(old.id);
    final token = guarded.captureSettings()!;
    final revision = guarded.currentSession!.revision;
    final snapshot = ChatSession(local, id: 'session-import', now: DateTime.utc(2026)).snapshot();
    characters.removed.add(local.id);
    expect(await guarded.importSession(token, snapshot, expectedRevision: revision), isFalse);
    expect(storage.records.containsKey(snapshot.id), isFalse);
    expect(guarded.sessions, hasLength(1));
    expect(guarded.characterSelectionError, isNotNull);
    characters.removed.clear();
    characters.cards[local.id] = CharacterCard(id: local.id, name: 'Latest',
        description: '', tags: const [], openingMessage: 'new', source: TestCharacterSource.imported);
    expect(await guarded.importSession(token, snapshot, expectedRevision: revision), isTrue);
    expect(guarded.sessionId, snapshot.id);
    expect(guarded.character!.name, 'Latest');
    expect(storage.records[snapshot.id]!.character.name, 'Latest');
    expect(storage.records[old.id]!.character.name, local.name);
    guarded.dispose();
  });

  test('tail fork checks admission but keeps historical frozen character', () async {
    final local = _a.withSource(TestCharacterSource.imported);
    final characters = MemoryCharacterRepository()..cards[local.id] = CharacterCard(
        id: local.id, name: 'Latest', description: '', tags: const [],
        openingMessage: 'changed', source: TestCharacterSource.imported);
    final old = ChatSession(local, id: 'session-source', now: DateTime.utc(2026));
    old.appendTurn(const ChatTurn(id: 'turn-source', userText: 'question',
        assistantText: 'answer', status: ChatTurnStatus.complete));
    storage.records[old.id] = old.snapshot();
    final guarded = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await guarded.ready;
    guarded.openSession(old.id);
    final target = guarded.captureMessage(ChatMessagePart.assistant, 'turn-source')!;
    characters.removed.add(local.id);
    expect(await guarded.forkMessage(target), isFalse);
    characters.removed.clear();
    expect(await guarded.forkMessage(target), isTrue);
    expect(guarded.sessionId, isNot(old.id));
    expect(guarded.character!.name, local.name);
    expect(guarded.turns.single.id, isNot('turn-source'));
    guarded.dispose();
  });

  test('late imported character admission cannot create after a newer selection', () async {
    final local = _a.withSource(TestCharacterSource.imported);
    final characters = MemoryCharacterRepository()..cards[local.id] = local;
    final old = ChatSession(local, id: 'session-source', now: DateTime.utc(2026));
    storage.records[old.id] = old.snapshot();
    final guarded = ChatViewModel(connections: connections, generation: transport,
        sessions: storage, characters: characters);
    await guarded.ready;
    guarded.openSession(old.id);
    final gate = Completer<void>();
    characters.admissionGate = gate.future;
    final snapshot = ChatSession(local, id: 'session-late-import', now: DateTime.utc(2026)).snapshot();
    final importing = guarded.importSession(guarded.captureSettings()!, snapshot,
        expectedRevision: guarded.currentSession!.revision);
    await _tick();
    await guarded.selectCharacter(_b);
    gate.complete();
    expect(await importing, isFalse);
    expect(guarded.character!.id, _b.id);
    expect(storage.records.containsKey(snapshot.id), isFalse);
    guarded.dispose();
  });

  test(
    'startup restores the latest transcript without reading a connection',
    () async {
      model.selectCharacter(_a);
      model.setDraft('saved draft');
      model.send('first');
      await _tick();
      transport.calls.single.text('saved reply');
      transport.calls.single.finish();
      await _tick();
      model.setDraft('next draft');
      await model.flush();
      final before = connections.loadAttempts;
      final restarted = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
      );
      await restarted.ready;
      expect(restarted.sessions, hasLength(1));
      expect(restarted.sessionId, restarted.sessions.single.id);
      expect(restarted.character?.id, _a.id);
      expect(connections.loadAttempts, before);
      expect(transport.calls, hasLength(1));
      restarted.openSession(restarted.sessions.single.id);
      expect(restarted.turns.single.assistantText, 'saved reply');
      expect(restarted.draft, 'next draft');
      expect(restarted.opening, 'Hello A');
      expect(transport.calls, hasLength(1));
      restarted.dispose();
    },
  );

  test(
    'loading blocks edits and sends, load failure is explicit and retryable',
    () async {
      final barrier = Completer<ChatSessionsLoadResult>();
      storage.loadBarrier = barrier.future;
      final gated = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
      );
      gated.selectCharacter(_a);
      gated.newSession(_a);
      gated.setDraft('should not replace loaded state');
      expect(gated.send('blocked'), isFalse);
      expect(gated.loading, isTrue);
      barrier.completeError(
        const ChatSessionFailure(ChatSessionFailureKind.load),
      );
      await gated.ready;
      expect(gated.loadFailed, isTrue);
      expect(gated.canSend, isFalse);
      expect(gated.character, isNull);
      expect(gated.draft, '');
      storage.loadBarrier = null;
      storage.hasUnreadableRecords = true;
      await gated.loadSessions();
      expect(gated.loadFailed, isFalse);
      expect(gated.hasUnreadableRecords, isTrue);
      gated.selectCharacter(_a);
      expect(gated.canSend, isTrue);
      expect(transport.calls, isEmpty);
      gated.dispose();
    },
  );

  test('initial character survives a failed startup load and is applied once after recovery', () async {
    storage.failLoad = true;
    final gated = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: _a,
    );
    await gated.ready;
    expect(gated.loadFailed, isTrue);
    expect(gated.character, isNull);
    expect(gated.canSend, isFalse);
    storage.failLoad = false;
    await gated.loadSessions();
    expect(gated.loadFailed, isFalse);
    expect(gated.character?.id, _a.id);
    expect(gated.canSend, isTrue);
    expect(gated.sessions, hasLength(1));
    await gated.loadSessions();
    expect(gated.sessions, hasLength(1));
    expect(gated.character?.id, _a.id);
    expect(connections.loadAttempts, 0);
    expect(transport.calls, isEmpty);
    gated.dispose();
  });

  test(
    'same character new chats have unique ids and isolated history/drafts',
    () async {
      model.selectCharacter(_a);
      final first = model.sessionId!;
      model.setDraft('first');
      model.send('first');
      await _tick();
      transport.calls.single.text('unfinished');
      await _tick();
      model.newSession();
      final second = model.sessionId!;
      expect(second, isNot(first));
      expect(model.draft, '');
      expect(model.turns, isEmpty);
      expect(model.busy, isFalse);
      model.setDraft('second draft');
      await model.flush();
      model.openSession(first);
      expect(model.turns.single.assistantText, 'unfinished');
      expect(model.turns.single.status, ChatTurnStatus.stopped);
      expect(model.draft, 'first');
      model.openSession(second);
      expect(model.draft, 'second draft');
      expect(transport.calls, hasLength(1));
      expect(storage.records.keys, containsAll([first, second]));
    },
  );

  test(
    'failed user-turn save blocks paid request and retry-save never resends',
    () async {
      model.selectCharacter(_a);
      await model.flush();
      storage.failSave = true;
      model.setDraft('retain');
      expect(model.send('retain'), isTrue);
      await _tick();
      expect(model.turns, isEmpty);
      expect(model.currentSession!.restoredTurnId, isNull);
      expect(model.busy, isFalse);
      expect(model.currentSession!.saveFailed, isTrue);
      expect(model.draft, 'retain');
      expect(transport.calls, isEmpty);
      expect(await model.retrySave(), isFalse);
      expect(transport.calls, isEmpty);
      storage.failSave = false;
      expect(await model.retrySave(), isTrue);
      expect(model.currentSession!.dirty, isFalse);
      expect(model.turns, isEmpty);
      expect(transport.calls, isEmpty);
      model.send(model.draft);
      await _tick();
      expect(model.turns, hasLength(1));
      expect(model.turns.single.userText, 'retain');
      expect(model.currentSession!.restoredTurnId, isNull);
      expect(transport.calls, hasLength(1));
    },
  );

  test(
    'stop during durable turn save prevents a late network request',
    () async {
      model.selectCharacter(_a);
      await model.flush();
      final barrier = Completer<void>();
      storage.saveBarrier = barrier.future;
      model.setDraft('pending');
      model.send('pending');
      expect(model.send('pending'), isFalse);
      await _tick();
      expect(transport.calls, isEmpty);
      expect(model.busy, isTrue);
      model.stop();
      expect(model.draft, 'pending');
      barrier.complete();
      await model.flush();
      expect(transport.calls, isEmpty);
      expect(
        storage.records[model.sessionId]!.turns.single.status,
        ChatTurnStatus.stopped,
      );
      expect(model.busy, isFalse);
    },
  );

  test(
    'late save in old chat cannot start request or clear another chat busy',
    () async {
      model.selectCharacter(_a);
      await model.flush();
      final barrier = Completer<void>();
      storage.saveBarrier = barrier.future;
      model.setDraft('old');
      model.send('old');
      await _tick();
      storage.saveBarrier = null;
      model.selectCharacter(_b);
      model.setDraft('new');
      model.send('new');
      await _tick();
      barrier.complete();
      await _tick();
      expect(transport.calls, hasLength(1));
      expect(
        transport.calls.single.messages.first.content,
        contains('B context'),
      );
      expect(model.busy, isTrue);
      expect(model.character!.id, 'b');
    },
  );

  test('restored retry ids cannot collide with new turn ids', () async {
    final session = ChatSession(
      _a,
      id: 'session-stored',
      now: DateTime.utc(2026),
    );
    session.appendTurn(
      const ChatTurn(
        id: 'turn-1',
        userText: 'old',
        assistantText: 'done',
        status: ChatTurnStatus.complete,
      ),
    );
    storage.records[session.id] = session.snapshot();
    final restarted = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
    );
    await restarted.ready;
    restarted.openSession(session.id);
    restarted.setDraft('new');
    restarted.send('new');
    await _tick();
    expect(restarted.turns, hasLength(2));
    expect(restarted.turns.last.id, isNot('turn-1'));
    expect(
      transport.calls.single.messages.map((m) => m.content),
      containsAll(['old', 'done', 'new']),
    );
    restarted.dispose();
  });

  test(
    'dispose flushes a stopped snapshot without late notifications',
    () async {
      final other = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
        initialCharacter: _a,
      );
      await other.ready;
      other.setDraft('unfinished');
      other.send('unfinished');
      await _tick();
      transport.calls.single.text('partial');
      await _tick();
      final id = other.sessionId!;
      var notifications = 0;
      other.addListener(() => notifications++);
      other.dispose();
      final before = notifications;
      await _tick();
      expect(storage.records[id]!.turns.single.status, ChatTurnStatus.stopped);
      expect(storage.records[id]!.turns.single.assistantText, 'partial');
      expect(storage.records[id]!.draft, 'unfinished');
      expect(notifications, before);
    },
  );
}
