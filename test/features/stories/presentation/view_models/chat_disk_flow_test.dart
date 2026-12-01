// 验证聊天状态机与真实本地仓库接线，覆盖落盘门禁、失败回滚和冷启动恢复。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_file_store.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_catalog.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _character = CharacterCard(
  id: 'synthetic-character',
  name: 'Synthetic',
  description: 'Synthetic context',
  tags: [],
  openingMessage: 'Hi {{char}}',
);

Future<void> _idle(ChatViewModel model) {
  if (!model.busy) return Future.value();
  final done = Completer<void>();
  void changed() {
    if (!model.busy) {
      model.removeListener(changed);
      done.complete();
    }
  }

  model.addListener(changed);
  return done.future;
}

/// 消息流投影会重建回合对象，回滚结果按内容核对。
void _expectRestoredTurn(ChatTurn actual, ChatTurn expected) {
  expect(actual.id, expected.id);
  expect(actual.userText, expected.userText);
  expect(actual.selectedReply, expected.selectedReply);
  expect(actual.replies, expected.replies);
  expect(actual.assistantText, expected.assistantText);
  expect(actual.status, expected.status);
}

void main() {
  late Directory directory;
  late LocalChatSessionRepository storage;
  late MemoryModelConnectionRepository connections;
  late _ObservedGeneration transport;
  late ChatViewModel model;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-chat-flow-');
    storage = LocalChatSessionRepository(
      documentsDirectory: () async => directory,
    );
    connections = MemoryModelConnectionRepository()
      ..connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'synthetic',
        modelId: 'synthetic',
      );
    transport = _ObservedGeneration();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
    );
    await model.ready;
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.memory.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'accepted turn reaches disk before generation, complete/draft reopen',
    () async {
      model.selectCharacter(_character);
      model.setDraft('first');
      model.send('first');
      final call = await transport.started.future;
      final durable = (await storage.loadAll()).sessions.single;
      expect(durable.turns.single.userText, 'first');
      expect(durable.turns.single.status, ChatTurnStatus.stopped);
      expect(durable.wasInterrupted, isTrue);
      call.text('complete reply');
      final idle = _idle(model);
      call.finish();
      await idle;
      model.setDraft('saved next draft');
      await model.flush();
      final stored = (await storage.loadAll()).sessions.single;
      expect(stored.turns.single.status, ChatTurnStatus.complete);
      expect(stored.turns.single.assistantText, 'complete reply');
      expect(stored.draft, 'saved next draft');
      expect(model.currentSession!.saveFailed, isFalse);
      final before = connections.loadAttempts;
      final cold = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: LocalChatSessionRepository(
          documentsDirectory: () async => directory,
        ),
      );
      await cold.ready;
      // 冷启动恢复最近会话，但不读取角色或模型连接。
      expect(cold.sessionId, stored.id);
      expect(cold.character?.id, _character.id);
      expect(connections.loadAttempts, before);
      cold.openSession(stored.id);
      expect(cold.opening, 'Hi Synthetic');
      expect(cold.draft, 'saved next draft');
      expect(cold.turns.single.assistantText, 'complete reply');
      cold.dispose();
      await cold.flush();
    },
  );

  test('mapper rejects oversized turn, then a shorter draft sends without losing history', () async {
    model.selectCharacter(_character);
    model.setDraft('first');
    expect(model.send('first'), isTrue);
    final first = await transport.started.future;
    final completed = _idle(model);
    first.text('saved reply');
    first.finish();
    await completed;
    await model.flush();
    final history = model.turns.single;
    final id = model.sessionId!;
    final file = File.fromUri(
      directory.uri.resolve(
        '${ChatSessionFileStore.defaultDirectoryName}/$id.json',
      ),
    );
    final committed = await file.readAsBytes();
    final large = 'x' * (ChatSessionMapper.maxUserText + 1);
    model.setDraft(large);
    expect(model.send(large), isTrue);
    await _idle(model);
    expect(model.currentSession!.saveFailed, isTrue);
    expect(model.currentSession!.dirty, isTrue);
    expect(model.turns, hasLength(1));
    _expectRestoredTurn(model.turns.single, history);
    expect(model.draft, large);
    expect(model.currentSession!.restoredTurnId, isNull);
    expect(model.retryableTurn, isNull);
    expect(transport.memory.calls, hasLength(1));
    expect(await file.readAsBytes(), committed);

    model.setDraft('short');
    expect(model.send(model.draft), isTrue);
    // Wait for either generation to start or the acceptance gate to reject.
    await Future.any([
      transport.nextStarted.future.then<void>((_) {}),
      _idle(model),
    ]);
    expect(transport.memory.calls, hasLength(2));
    final next = transport.memory.calls.last;
    _expectRestoredTurn(model.turns.first, history);
    expect(next.messages.first.content, contains('Synthetic context'));
    expect(next.messages.skip(1).map((message) => message.content), [
      '[开始新的对话]',
      'Hi Synthetic',
      'first',
      'saved reply',
      'short',
    ]);
    final pending = (await storage.loadAll()).sessions.single;
    expect(pending.turns.map((turn) => turn.userText), ['first', 'short']);
    final finished = _idle(model);
    next.text('short reply');
    next.finish();
    await finished;
    await model.flush();
    expect(model.currentSession!.saveFailed, isFalse);
    final stored = (await storage.loadAll()).sessions.single;
    expect(stored.turns.map((turn) => turn.status), [
      ChatTurnStatus.complete,
      ChatTurnStatus.complete,
    ]);
    expect(stored.turns.first.assistantText, history.assistantText);
  });

  test('stop before uncertain publish failure clears restored id without rewriting disk', () async {
    model.dispose();
    await model.flush();
    final fileStore = _FailOncePublicationStore();
    storage = LocalChatSessionRepository(
      documentsDirectory: () async => directory,
      fileStore: fileStore,
    );
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: _character,
    );
    await model.ready;
    await model.flush();
    final id = model.sessionId!;
    final publishes = fileStore.publishes;
    fileStore.failAfterPublish = true;
    model.setDraft('uncertain');
    var stopped = false;
    void stopDuringAcceptance() {
      if (!stopped && model.busy && model.turns.isNotEmpty) {
        stopped = true;
        model.stop();
      }
    }

    final rolledBack = Completer<void>();
    void waitForRollback() {
      if (!model.busy &&
          model.turns.isEmpty &&
          model.currentSession!.saveFailed &&
          !rolledBack.isCompleted) {
        rolledBack.complete();
      }
    }

    model.addListener(waitForRollback);
    model.addListener(stopDuringAcceptance);
    expect(model.send(model.draft), isTrue);
    await rolledBack.future;
    model.removeListener(waitForRollback);
    model.removeListener(stopDuringAcceptance);
    expect(stopped, isTrue);
    expect(transport.memory.calls, isEmpty);
    expect(model.turns, isEmpty);
    expect(model.draft, 'uncertain');
    expect(model.currentSession!.restoredTurnId, isNull);
    expect(model.currentSession!.saveFailed, isTrue);
    expect(fileStore.publishes, publishes + 1);
    final durable = ChatSessionMapper.decode(
      await File.fromUri(
        directory.uri.resolve(
          '${ChatSessionFileStore.defaultDirectoryName}/$id.json',
        ),
      ).readAsBytes(),
      fileId: id,
      recoverInterrupted: false,
    );
    expect(durable.turns.single.status, ChatTurnStatus.generating);
    expect(durable.turns.single.userText, 'uncertain');
    expect(model.currentSession!.revision, greaterThan(durable.revision));
    expect(fileStore.publishes, publishes + 1);

    fileStore.failAfterPublish = false;
    expect(await model.retrySave(), isTrue);
    expect(fileStore.publishes, publishes + 2);
    expect(transport.memory.calls, isEmpty);
    final reconciled = (await storage.loadAll()).sessions.single;
    expect(reconciled.turns, isEmpty);
    expect(reconciled.draft, 'uncertain');
    expect(reconciled.restoredTurnId, isNull);
    expect(reconciled.revision, greaterThan(durable.revision));
    expect(model.currentSession!.saveFailed, isFalse);
  });

  test('unselected draft survives reopening stored draft and transfers once to a new chat', () async {
    final existing = ChatSession(
      _character,
      id: 'session-existing',
      now: DateTime.utc(2026),
    )..draft = 'B stored draft';
    await storage.save(existing.snapshot());
    // 无会话时输入的草稿独立保存；并入恢复记录后打开会话不覆盖其存储草稿。
    model.setDraft('A unselected draft');
    ChatSessionCatalog.markRestored(storage, sessionId: existing.id);
    expect(await model.refreshRestoredSessions(), isTrue);
    model.openSession(existing.id);
    expect(model.sessionId, existing.id);
    expect(model.draft, 'B stored draft');
    await model.flush();
    expect((await storage.loadAll()).sessions.single.draft, 'B stored draft');
    model.newSession();
    final transferredId = model.sessionId!;
    expect(model.draft, 'A unselected draft');
    model.newSession();
    expect(model.draft, '');
    await model.flush();
    model.openSession(existing.id);
    expect(model.draft, 'B stored draft');
    model.openSession(transferredId);
    expect(model.draft, 'A unselected draft');
    expect(model.sessions, hasLength(3));
    expect(connections.loadAttempts, 0);
    expect(transport.memory.calls, isEmpty);
  });

  test(
    'retry error clearing gets its own saved revision while loading connection',
    () async {
      model.selectCharacter(_character);
      model.setDraft('retry');
      model.send('retry');
      final call = await transport.started.future;
      final idle = _idle(model);
      call.fail(const ChatFailure(ChatFailureKind.authentication));
      await idle;
      await model.flush();
      final failedRevision = model.currentSession!.revision;
      final barrier = Completer<ModelConnection?>();
      connections.loadBarrier = barrier.future;
      model.retryLast();
      expect(model.failure, isNull);
      expect(model.currentSession!.revision, greaterThan(failedRevision));
      await model.flush();
      expect(model.currentSession!.saveFailed, isFalse);
      expect((await storage.loadAll()).sessions.single.failure, isNull);
      model.stop();
      barrier.complete(connections.connection);
      await model.flush();
      expect(transport.memory.calls, hasLength(1));
    },
  );

  test(
    'cold view model commits interrupted recovery without resending',
    () async {
      model.selectCharacter(_character);
      model.setDraft('unfinished');
      model.send('unfinished');
      final call = await transport.started.future;
      call.text('partial reply');
      final delta = Completer<void>();
      void changed() {
        if (model.turns.single.assistantText == 'partial reply') {
          model.removeListener(changed);
          delta.complete();
        }
      }

      model.addListener(changed);
      await delta.future;
      await model.flush();
      final cold = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: LocalChatSessionRepository(
          documentsDirectory: () async => directory,
        ),
      );
      await cold.ready;
      await cold.flush();
      // 冷启动恢复最近会话并直接显示其内容，不重新发送。
      expect(cold.sessionId, cold.sessions.single.id);
      expect(cold.character?.id, _character.id);
      expect(cold.sessions.single.turns.single.status, ChatTurnStatus.stopped);
      expect(cold.sessions.single.failure, ChatFailureKind.interrupted);
      cold.openSession(cold.sessions.single.id);
      expect(cold.draft, 'unfinished');
      expect(cold.turns.single.assistantText, 'partial reply');
      expect(cold.retryableTurn!.id, model.turns.single.id);
      expect(transport.memory.calls, hasLength(1));
      expect(cold.currentSession!.dirty, isFalse);
      final stored = (await storage.loadAll()).sessions.single;
      expect(stored.wasInterrupted, isFalse);
      expect(stored.turns.single.status, ChatTurnStatus.stopped);
      cold.dispose();
      await cold.flush();
    },
  );
}

final class _ObservedGeneration implements ChatGenerationRepository {
  final memory = MemoryChatGenerationRepository();
  final started = Completer<MemoryChatGeneration>();
  final nextStarted = Completer<MemoryChatGeneration>();

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    memory.generate(
      connection: connection,
      messages: messages,
      sampling: sampling,
    );
    final call = memory.calls.last;
    if (!started.isCompleted) started.complete(call);
    if (memory.calls.length > 1 && !nextStarted.isCompleted) {
      nextStarted.complete(call);
    }
    return call;
  }
}

final class _FailOncePublicationStore extends ChatSessionFileStore {
  bool failAfterPublish = false;
  int publishes = 0;

  @override
  Future<void> publish(File pending, File destination) async {
    await super.publish(pending, destination);
    publishes++;
    if (failAfterPublish) {
      failAfterPublish = false;
      throw const FileSystemException('synthetic post-publish failure');
    }
  }
}
