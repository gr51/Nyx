// 验证路由快照、持久化门禁、轮询重试和重新生成分配，冷启动不自动请求。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _character = CharacterCard(
  id: 'synthetic',
  name: '合成角色',
  description: '测试',
  tags: [],
  openingMessage: 'hello',
);
const _a = ModelReference(providerId: 'provider-a', modelId: 'model-a');
const _b = ModelReference(providerId: 'provider-b', modelId: 'group/remote');
const _target = RoutingModelTarget('route-a');

ModelConfiguration _config({
  ModelRoutingStrategy strategy = ModelRoutingStrategy.roundRobin,
  int version = 1,
  ModelTarget target = _target,
  bool reverse = false,
}) => ModelConfiguration(
  providers: [
    ModelProvider(
      id: 'provider-a',
      name: 'A',
      baseUrl: 'https://a.invalid/v1',
      apiKey: 'synthetic-secret-a',
      modelIds: ['model-a'],
    ),
    ModelProvider(
      id: 'provider-b',
      name: 'B',
      baseUrl: 'https://b.invalid/v1',
      apiKey: 'synthetic-secret-b',
      modelIds: ['group/remote'],
    ),
  ],
  groups: [
    ModelRoutingGroup(
      id: 'route-a',
      name: '路由',
      members: reverse ? [_b, _a] : [_a, _b],
      version: version,
      strategy: strategy,
      picked: _a,
      maxAttempts: strategy == ModelRoutingStrategy.ordered ? 2 : 1,
    ),
  ],
  currentTarget: target,
);

Future<void> _tick() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatSessionRepository storage;
  late MemoryChatGenerationRepository transport;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()..configuration = _config();
    storage = MemoryChatSessionRepository();
    transport = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: _character,
    );
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    model.dispose();
    await transport.dispose();
  });

  Future<void> send(String text) async {
    model.setDraft(text);
    expect(model.send(text), isTrue);
    await _tick();
  }

  test('pending roundRobin position is durable before request; retry never consumes another slot', () async {
    storage.beforeSave = (snapshot) async {
      if (snapshot.turns.isNotEmpty &&
          snapshot.turns.last.status == ChatTurnStatus.generating) {
        expect(transport.calls, isEmpty);
        expect(snapshot.routingCursors.single.nextIndex, 1);
        expect(snapshot.turns.last.routing!.rotationIndex, 0);
      }
    };
    await send('first');
    storage.beforeSave = null;
    expect(transport.calls.single.connection.modelId, 'model-a');
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();
    final id = model.turns.single.id;
    expect(model.retryLast(), isTrue);
    await _tick();
    expect(model.turns.single.id, id);
    expect(model.turns.single.routing!.rotationIndex, 0);
    expect(model.currentSession!.routingCursors.single.nextIndex, 1);
    expect(transport.calls.last.connection.modelId, 'model-a');
    transport.calls.last.text('answer');
    transport.calls.last.finish();
    await _tick();
    await send('next');
    expect(transport.calls.last.connection.modelId, 'group/remote');
    expect(model.turns.last.routing!.rotationIndex, 1);
    expect(model.currentSession!.routingCursors.single.nextIndex, 0);
  });

  test('save failure rolls back allocation, zero requests, retry-save does not generate', () async {
    storage.failSave = true;
    await send('retain');
    expect(transport.calls, isEmpty);
    expect(model.currentSession!.routingCursors, isEmpty);
    expect(model.turns, isEmpty);
    expect(model.draft, 'retain');
    storage.failSave = false;
    expect(await model.retrySave(), isTrue);
    expect(transport.calls, isEmpty);
    expect(model.retryLast(), isFalse);
    expect(model.send(model.draft), isTrue);
    await _tick();
    expect(model.turns.single.id, isNot('turn-1'));
    expect(transport.calls.single.connection.modelId, 'model-a');
    expect(model.currentSession!.routingCursors.single.nextIndex, 1);
  });

  test('regeneration allocates a fresh rotation while retry keeps the selected reply slot', () async {
    await send('first');
    transport.calls.last
      ..text('original')
      ..finish();
    await _tick();
    final original = model.turns.single;
    final cursors = model.currentSession!.routingCursors;
    storage.failSave = true;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(transport.calls, hasLength(1));
    // 保存失败回滚经消息流投影重建回合对象，按内容确认原回合未变。
    final restored = model.turns.single;
    expect(restored.id, original.id);
    expect(restored.userText, original.userText);
    expect(restored.selectedReply, original.selectedReply);
    expect(restored.replies, original.replies);
    expect(restored.status, original.status);
    expect(restored.routing, original.routing);
    expect(model.currentSession!.routingCursors, same(cursors));

    storage.failSave = false;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(transport.calls.last.connection.modelId, 'group/remote');
    expect(model.turns.single.routing!.rotationIndex, 1);
    expect(model.currentSession!.routingCursors.single.nextIndex, 0);
    transport.calls.last.text('partial');
    await _tick();
    model.stop();
    expect(model.retryLast(), isTrue);
    await _tick();
    expect(transport.calls.last.connection.modelId, 'group/remote');
    expect(model.turns.single.replies, hasLength(2));
    expect(model.currentSession!.routingCursors.single.nextIndex, 0);
    transport.calls.last
      ..text('retried')
      ..finish();
    await _tick();

    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(transport.calls.last.connection.modelId, 'model-a');
    expect(model.turns.single.replies, hasLength(3));
    expect(model.currentSession!.routingCursors.single.nextIndex, 1);
    model.stop();
  });

  test(
    'failed retry save preserves prior index and actual-attempt history',
    () async {
      await send('first');
      transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
      await _tick();
      await model.flush();
      final previous = model.turns.single.routing;
      storage.failSave = true;
      model.retryLast();
      await _tick();
      expect(transport.calls, hasLength(1));
      expect(model.turns.single.routing, same(previous));
      expect(model.currentSession!.routingCursors.single.nextIndex, 1);
    },
  );

  test('stop and failed pending save roll back before another submission allocates', () async {
    final barrier = Completer<void>();
    storage.saveBarrier = barrier.future;
    storage.failSave = true;
    await send('first');
    model.stop();
    model.setDraft('second');
    model.send('second');
    await _tick();
    expect(transport.calls, isEmpty);
    barrier.complete();
    await _tick();
    await _tick();
    expect(transport.calls, isEmpty);
    expect(model.currentSession!.turns, isEmpty);
    expect(model.currentSession!.routingCursors, isEmpty);
    storage.failSave = false;
    storage.saveBarrier = null;
    model.setDraft('second');
    expect(model.send(model.draft), isTrue);
    await _tick();
    expect(transport.calls, hasLength(1));
    expect(transport.calls.single.connection.modelId, 'model-a');
  });

  test('switch, flush and draft checkpoints never save tentative allocation after gate fails', () async {
    final oldId = model.sessionId!;
    final barrier = Completer<void>();
    var rejected = false;
    storage.beforeSave = (snapshot) async {
      if (snapshot.id == oldId && snapshot.turns.isNotEmpty && !rejected) {
        await barrier.future;
        rejected = true;
        throw StateError('synthetic failed acceptance');
      }
    };
    await send('tentative');
    model.setDraft('new draft');
    final flushed = model.flush();
    model.newSession();
    barrier.complete();
    await flushed;
    await _tick();
    expect(transport.calls, isEmpty);
    expect(storage.records[oldId]!.routingCursors, isEmpty);
    expect(storage.records[oldId]!.turns, isEmpty);
    model.openSession(oldId);
    expect(model.currentSession!.routingCursors, isEmpty);
    expect(model.turns, isEmpty);
    expect(model.draft, 'new draft');
    await model.retrySave();
    expect(storage.records[oldId]!.routingCursors, isEmpty);
  });

  test('midflight config edits never retarget frozen candidates; next send uses current config', () async {
    connections.configuration = _config(strategy: ModelRoutingStrategy.ordered);
    await send('frozen');
    final first = transport.calls.single;
    connections.configuration = _config(target: const DirectModelTarget(_b))
        .putProvider(
          ModelProvider(
            id: 'provider-b',
            name: 'new B',
            baseUrl: 'https://changed.invalid/v1',
            apiKey: 'new-synthetic-secret',
            modelIds: ['group/remote'],
          ),
        );
    model.setDraft('next draft');
    first.fail(
      const ChatFailure(
        ChatFailureKind.request,
        phase: ChatFailurePhase.responseRejected,
        statusCode: 503,
      ),
    );
    await _tick();
    expect(transport.calls, hasLength(2));
    expect(transport.calls.last.connection.baseUrl, 'https://b.invalid/v1');
    expect(
      transport.calls.last.connection.apiKey,
      _config().connection(_b)!.apiKey,
    );
    expect(
      transport.calls.last.messages.map((m) => m.content),
      first.messages.map((m) => m.content),
    );
    expect(model.turns, hasLength(1));
    expect(model.failure, isNull);
    expect(model.busy, isTrue);
    expect(model.draft, 'next draft');
    transport.calls.last.text('answer');
    transport.calls.last.finish();
    await _tick();
    expect(model.turns.single.routing!.attempts.map((a) => a.result), [
      ChatRouteResult.failed,
      ChatRouteResult.complete,
    ]);
    await send('next');
    expect(
      transport.calls.last.connection.baseUrl,
      'https://changed.invalid/v1',
    );
    expect(model.turns.last.routing!.target, const DirectModelTarget(_b));
  });

  test('changed group definition replans retry but changed default does not replace its target', () async {
    await send('first');
    transport.calls.single.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();
    connections.configuration = _config(version: 2, reverse: true);
    model.retryLast();
    await _tick();
    expect(transport.calls.last.connection.modelId, 'group/remote');
    expect(model.turns.single.routing!.groupVersion, 2);
    expect(model.turns.single.routing!.rotationIndex, 0);
    expect(model.currentSession!.routingCursors.single.groupVersion, 2);
    transport.calls.last.fail(const ChatFailure(ChatFailureKind.timeout));
    await _tick();
    connections.configuration = _config(target: const DirectModelTarget(_a));
    model.retryLast();
    await _tick();
    expect(transport.calls.last.connection.modelId, 'model-a');
    expect(model.turns.single.routing!.target, _config().currentTarget);
    expect(model.turns.single.routing!.rotationIndex, 0);
  });

  test('coldstart retains roundRobin cursor and interrupted attempt but never resumes requests', () async {
    await send('first');
    transport.calls.single.text('partial');
    await _tick();
    await model.flush();
    final snapshot = storage.records[model.sessionId]!;
    final bytes = ChatSessionMapper.encodeBytes(snapshot);
    final serialized = utf8.decode(bytes);
    expect(jsonDecode(serialized)['version'], ChatSessionMapper.currentVersion);
    for (final forbidden in [
      'https://',
      'synthetic-secret',
      'baseUrl',
      'apiKey',
      'authorization',
      'rawError',
    ]) {
      expect(serialized, isNot(contains(forbidden)));
    }
    final restoredStore = MemoryChatSessionRepository();
    restoredStore.records[snapshot.id] = ChatSessionMapper.decode(
      bytes,
      fileId: snapshot.id,
    );
    final restoredTransport = MemoryChatGenerationRepository();
    final restored = ChatViewModel(
      connections: connections,
      generation: restoredTransport,
      sessions: restoredStore,
    );
    await restored.ready;
    restored.openSession(snapshot.id);
    expect(restoredTransport.calls, isEmpty);
    expect(
      restored.turns.single.routing!.attempts.single.result,
      ChatRouteResult.interrupted,
    );
    expect(restored.currentSession!.routingCursors.single.nextIndex, 1);
    restored.retryLast();
    await _tick();
    expect(restoredTransport.calls.single.connection.modelId, 'model-a');
    restoredTransport.calls.single.text('done');
    restoredTransport.calls.single.finish();
    await _tick();
    restored.setDraft('next');
    restored.send('next');
    await _tick();
    expect(restoredTransport.calls.last.connection.modelId, 'group/remote');
    restored.dispose();
    await restoredTransport.dispose();
  });

  test('invalid target fails before accepting a turn', () async {
    connections.configuration = _config(
      target: const RoutingModelTarget('missing'),
    );
    await send('keep');
    expect(model.turns, isEmpty);
    expect(model.draft, 'keep');
    expect(model.failure, ChatFailureKind.notConfigured);
    expect(transport.calls, isEmpty);
  });
}
