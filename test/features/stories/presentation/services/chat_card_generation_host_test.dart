// 用虚拟模型和原生租约验证逐次确认、文档隔离、保存屏障与无聊天副作用。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/data/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'host-fixture',
  name: 'Fixture',
  description: 'Character prompt',
  openingMessage: 'Opening',
  tags: [],
);
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'fake-fixture',
  modelId: 'fake-model',
);

void main() {
  late _Fixture fixture;

  setUp(() async {
    fixture = _Fixture();
    await fixture.ready();
  });
  tearDown(() => fixture.dispose());

  test(
    'preset returns final text and preserves draft, turns and once state',
    () async {
      final session = fixture.model.currentSession!;
      final revision = session.revision;
      final cursors = List.of(session.routingCursors);
      final saves = fixture.sessions.saveAttempts;
      final request = fixture.start(config: {'user_input': 'Approved input'});
      await _until(() => fixture.generation.calls.isNotEmpty);
      expect(fixture.proposals, hasLength(1));
      expect(fixture.proposals.single.presetInput, 'Approved input');
      final transport = fixture.generation.calls.single;
      final prompt = transport.messages.map((m) => m.content).join('\n');
      expect(prompt, contains('Approved input'));
      expect(prompt, contains('History answer'));
      transport.reasoning('must stay private');
      transport.text('final ');
      transport.text('text');
      transport.finish();
      expect(await request.work, 'final text');
      expect(await request.rpc, 'final text');
      expect(session.revision, revision);
      expect(session.routingCursors, cursors);
      expect(fixture.model.draft, 'Unsent draft');
      expect(fixture.model.turns.single.id, 'old-turn');
      expect(fixture.model.turns.single.assistantText, 'History answer');
      expect(fixture.model.completedReplySerial, 0);
      expect(fixture.sessions.saveAttempts, saves);
      expect(fixture.nativeReads, 0);
      expect(fixture.onceConsumption, 0);
    },
  );

  test('raw copies the exact ordered messages before confirmation', () async {
    final gate = fixture.holdConfirmation();
    final prompts = <Object?>[
      {'role': 'system', 'content': 'Raw system'},
      {'role': 'assistant', 'content': 'Raw prefix'},
      {'role': 'user', 'content': 'Raw question'},
    ];
    final request = fixture.start(
      method: 'generate.raw',
      config: {'ordered_prompts': prompts, 'should_stream': false},
    );
    await _until(() => fixture.proposals.isNotEmpty);
    final proposal = fixture.proposals.single;
    expect(proposal.presetInput, isNull);
    expect(() => proposal.rawMessages!.clear(), throwsUnsupportedError);
    prompts.clear();
    gate.complete(true);
    await _until(() => fixture.generation.calls.isNotEmpty);
    final call = fixture.generation.calls.single;
    expect(call.messages.map((m) => (m.role, m.content)).toList(), [
      (ChatMessageRole.system, 'Raw system'),
      (ChatMessageRole.assistant, 'Raw prefix'),
      (ChatMessageRole.user, 'Raw question'),
    ]);
    call.text('raw result');
    call.finish();
    expect(await request.work, 'raw result');
    expect(fixture.model.draft, 'Unsent draft');
    expect(fixture.model.turns.single.assistantText, 'History answer');
    expect(fixture.nativeReads, 0);
    expect(fixture.onceConsumption, 0);
  });

  test('denial and confirmation errors never acquire a route', () async {
    fixture.confirm = (_, {required isCurrent, required revoked}) => false;
    final denied = fixture.start();
    await expectLater(
      denied.work,
      _hostError(ChatCardGenerationHostError.denied),
    );
    fixture.confirm = (_, {required isCurrent, required revoked}) =>
        throw StateError('private fixture detail');
    final failed = fixture.start();
    await expectLater(
      failed.work,
      _hostError(ChatCardGenerationHostError.unavailable),
    );
    expect(fixture.connections.loadAttempts, 0);
    expect(fixture.generation.calls, isEmpty);
  });

  test(
    'two documents using one generation ID cannot cancel each other',
    () async {
      final a = fixture.start(document: 'a', config: {'generation_id': 'same'});
      await _until(() => fixture.generation.calls.length == 1);
      final gate = fixture.holdConfirmation();
      final b = fixture.start(document: 'b', config: {'generation_id': 'same'});
      await _until(() => fixture.proposals.length == 2);
      expect(await fixture.cancel('same', document: 'c').work, isFalse);
      expect(await fixture.cancel('same', document: 'b').work, isTrue);
      expect(fixture.generation.calls.single.cancellations, 0);
      gate.complete(true);
      await expectLater(
        b.work,
        _hostError(ChatCardGenerationHostError.revoked),
      );
      final transport = fixture.generation.calls.single;
      transport.text('a still alive');
      transport.finish();
      expect(await a.work, 'a still alive');
      expect(await fixture.cancel('same', document: 'a').work, isFalse);
    },
  );

  test('reload nonce and frame identity both isolate cancellation', () async {
    final request = fixture.start(config: {'generation_id': 'same'});
    await _until(() => fixture.generation.calls.isNotEmpty);
    expect(await fixture.cancel('same', document: 'b').work, isFalse);
    expect(
      await fixture.cancel('same', frame: 'different-frame').work,
      isFalse,
    );
    expect(await fixture.cancel('same').work, isTrue);
    await expectLater(request.work, throwsA(isA<ChatFailure>()));
    expect(fixture.generation.calls.single.cancellations, greaterThan(0));
  });

  test(
    'cancellation keeps a pending confirmation charged until it settles',
    () async {
      final gate = fixture.holdConfirmation();
      final pending = fixture.start(config: {'generation_id': 'cancel-me'});
      await _until(() => fixture.proposals.isNotEmpty);
      expect(await fixture.cancel('cancel-me').work, isTrue);
      await fixture.revocations.single;
      expect(fixture.checks.single(), isFalse);
      final replacement = fixture.start();
      await expectLater(
        replacement.work,
        _hostError(ChatCardGenerationHostError.busy),
      );
      expect(fixture.proposals, hasLength(1));
      gate.complete(true);
      await expectLater(
        pending.work,
        _hostError(ChatCardGenerationHostError.revoked),
      );
      expect(fixture.connections.loadAttempts, 0);
    },
  );

  test('four unsettled documents exhaust finite host capacity', () async {
    final gate = fixture.holdConfirmation();
    final pending = [
      for (final document in ['a', 'b', 'c', 'd'])
        fixture.start(document: document),
    ];
    await _until(() => fixture.proposals.length == 4);
    final excess = fixture.start(document: 'e');
    await expectLater(
      excess.work,
      _hostError(ChatCardGenerationHostError.busy),
    );
    fixture.host.close();
    for (final revoked in fixture.revocations) {
      await revoked;
    }
    gate.complete(true);
    for (final request in pending) {
      await expectLater(
        request.work,
        _hostError(ChatCardGenerationHostError.revoked),
      );
    }
    expect(fixture.generation.calls, isEmpty);
  });

  test('already revoked lease never presents confirmation', () async {
    final request = fixture.start(revokeBeforeDispatch: true);
    await expectLater(
      request.work,
      _hostError(ChatCardGenerationHostError.revoked),
    );
    expect(fixture.proposals, isEmpty);
    expect(fixture.connections.loadAttempts, 0);
  });

  test(
    'native timeout dismisses confirmation and rejects late approval',
    () async {
      final gate = fixture.holdConfirmation();
      final request = fixture.start();
      await _until(() => fixture.proposals.isNotEmpty);
      fixture.expire();
      expect(request.lease.isCurrent(), isFalse);
      await fixture.revocations.single;
      await expectLater(
        request.rpc,
        throwsA(isA<CompatibilityScriptLeaseRejection>()),
      );
      // The actual adapter future remains charged, independently of the RPC.
      var settled = false;
      unawaited(
        request.work.then<void>(
          (_) => settled = true,
          onError: (Object _) => settled = true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);
      gate.complete(true);
      await expectLater(
        request.work,
        _hostError(ChatCardGenerationHostError.revoked),
      );
      expect(fixture.connections.loadAttempts, 0);
    },
  );

  for (final change in ['session', 'revision', 'authorization', 'close']) {
    test(
      '$change while confirming rejects late approval without transport',
      () async {
        final gate = fixture.holdConfirmation();
        final request = fixture.start();
        await _until(() => fixture.proposals.isNotEmpty);
        switch (change) {
          case 'session':
            fixture.model.openSession('b');
            fixture.model.openSession('a');
          case 'revision':
            fixture.model.setDraft('Changed during confirmation');
          case 'authorization':
            fixture.authorized = false;
          case 'close':
            fixture.host.close();
        }
        gate.complete(true);
        await expectLater(
          request.work,
          _hostError(ChatCardGenerationHostError.revoked),
        );
        expect(fixture.connections.loadAttempts, 0);
        expect(fixture.generation.calls, isEmpty);
      },
    );
  }

  test('save failure blocks route and transport', () async {
    fixture.sessions.failSave = true;
    fixture.model.setDraft('Dirty before approval');
    final request = fixture.start();
    await expectLater(request.work, _chatError(ChatFailureKind.interrupted));
    expect(fixture.connections.loadAttempts, 0);
    expect(fixture.generation.calls, isEmpty);
    fixture.sessions.failSave = false;
  });

  test(
    'revocation during save cannot acquire a route after save resolves',
    () async {
      final gate = fixture.holdSave();
      fixture.model.setDraft('Dirty before approval');
      final saves = fixture.sessions.saveAttempts;
      final request = fixture.start();
      await _until(() => fixture.sessions.saveAttempts > saves);
      fixture.revoke(request);
      await expectLater(request.work, _chatError(ChatFailureKind.interrupted));
      gate.complete();
      await fixture.model.flush();
      expect(fixture.connections.loadAttempts, 0);
      expect(fixture.generation.calls, isEmpty);
    },
  );

  test(
    'timeout during route loading rejects completion and late transport',
    () async {
      final gate = fixture.holdRoute();
      final request = fixture.start();
      await _until(() => fixture.connections.loadAttempts == 1);
      fixture.expire();
      expect(request.lease.isCurrent(), isFalse);
      await expectLater(request.work, _chatError(ChatFailureKind.interrupted));
      gate.complete(fixture.connections.configuration);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.generation.calls, isEmpty);
    },
  );

  test(
    'session switch cancels active transport and discards late text',
    () async {
      final request = fixture.start();
      await _until(() => fixture.generation.calls.isNotEmpty);
      final call = fixture.generation.calls.single;
      call.text('partial');
      fixture.model.openSession('b');
      await expectLater(request.work, _chatError(ChatFailureKind.interrupted));
      expect(call.cancellations, greaterThan(0));
      call.text('late');
      call.finish();
      fixture.model.openSession('a');
      expect(fixture.model.turns.single.assistantText, 'History answer');
      expect(fixture.model.draft, 'Unsent draft');
    },
  );

  test('partial length completion is a failure, never success text', () async {
    final request = fixture.start();
    await _until(() => fixture.generation.calls.isNotEmpty);
    fixture.generation.calls.single
      ..text('partial')
      ..finish(ChatFinishReason.length);
    await expectLater(request.work, _chatError(ChatFailureKind.length));
  });

  final invalid = <Map<String, Object?>>[
    {'should_stream': true},
    {'should_stream': null},
    {
      'custom_api': {'model': 'external'},
    },
    {'preset_name': 'in_use'},
    // config.injects 已由 params.injectedPrompts 取代，空列表是有效配置；
    // 注入条目的无效形状由下方的 registered prompt injections 用例覆盖。
    {'overrides': <String, Object>{}},
    {'max_chat_history': 0},
    {'image': 'https://example.invalid/image'},
    {'should_silence': false},
    {'should_return_reasoning': false},
    {'tools': <Object>[]},
    {'user_input': 1},
    {'generation_id': ''},
    {'generation_id': null},
    {'ordered_prompts': <Object>[]},
    {'frameId': 'spoof'},
  ];
  for (var index = 0; index < invalid.length; index++) {
    test(
      'unsupported preset config $index rejects before confirmation',
      () async {
        final request = fixture.start(config: invalid[index]);
        await expectLater(
          request.work,
          _hostError(ChatCardGenerationHostError.invalid),
        );
        expect(fixture.proposals, isEmpty);
        expect(fixture.connections.loadAttempts, 0);
      },
    );
  }

  test(
    'raw rejects placeholders, images, bad roles and ambiguous input',
    () async {
      for (final config in <Map<String, Object?>>[
        {},
        {'ordered_prompts': <Object>[]},
        {
          'ordered_prompts': ['chat_history'],
        },
        {
          'ordered_prompts': [
            {'role': 'tool', 'content': 'text'},
          ],
        },
        {
          'ordered_prompts': [
            {'role': 'user', 'content': 1},
          ],
        },
        {
          'ordered_prompts': [
            {'role': 'user', 'content': 'text', 'image': 'x'},
          ],
        },
        {
          'user_input': 'ambiguous',
          'ordered_prompts': [
            {'role': 'user', 'content': 'text'},
          ],
        },
      ]) {
        final request = fixture.start(method: 'generate.raw', config: config);
        await expectLater(
          request.work,
          _hostError(ChatCardGenerationHostError.invalid),
        );
      }
      expect(fixture.proposals, isEmpty);
      expect(fixture.generation.calls, isEmpty);
    },
  );

  test(
    'registered prompt injections and oversized text never prompt or route',
    () async {
      final injected = fixture.start(
        injectedPrompts: [
          {'content': 'once injection'},
        ],
      );
      await expectLater(
        injected.work,
        _hostError(ChatCardGenerationHostError.invalid),
      );
      final tooLarge = fixture.start(
        config: {'user_input': '文' * (128 * 1024)},
      );
      await expectLater(
        tooLarge.work,
        _chatError(ChatFailureKind.requestTooLarge),
      );
      final tooMany = fixture.start(
        method: 'generate.raw',
        config: {
          'ordered_prompts': List.filled(257, {'role': 'user', 'content': ''}),
        },
      );
      await expectLater(
        tooMany.work,
        _chatError(ChatFailureKind.requestTooLarge),
      );
      expect(fixture.proposals, isEmpty);
      expect(fixture.connections.loadAttempts, 0);
      expect(fixture.onceConsumption, 0);
    },
  );
}

Matcher _hostError(ChatCardGenerationHostError code) => throwsA(
  isA<ChatCardGenerationHostFailure>().having((e) => e.code, 'code', code),
);
Matcher _chatError(ChatFailureKind kind) =>
    throwsA(isA<ChatFailure>().having((e) => e.kind, 'kind', kind));

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 250 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

final class _Request {
  late CompatibilityScriptIdentity identity;
  late CompatibilityScriptLease lease;
  late Future<Object> work;
  late Future<Object?> rpc;
}

final class _Fixture {
  final generation = MemoryChatGenerationRepository();
  final sessions = MemoryChatSessionRepository();
  final connections = MemoryModelConnectionRepository()
    ..connection = _connection;
  late final ChatViewModel model;
  late final ChatCardGenerationHost host;
  late final leases = CompatibilityScriptLeaseRegistry(monotonicNow: () => now)
    ..beginGeneration(1);
  Duration now = Duration.zero;
  int sequence = 0;
  bool authorized = true;
  int nativeReads = 0;
  int onceConsumption = 0;
  final proposals = <ChatCardGenerationRequest>[];
  final revocations = <Future<void>>[];
  final checks = <bool Function()>[];
  final requests = <_Request>[];
  final confirmationGates = <Completer<bool>>[];
  final saveGates = <Completer<void>>[];
  final routeGates = <Completer<ModelConfiguration>>[];
  ChatCardGenerationConfirm confirm = (
    _, {
    required isCurrent,
    required revoked,
  }) => true;

  Future<void> ready() async {
    final date = DateTime.utc(2026);
    sessions.records['a'] = ChatSessionSnapshot(
      id: 'a',
      character: _card,
      opening: 'Opening',
      createdAt: date,
      updatedAt: date,
      revision: 1,
      draft: 'Unsent draft',
      turns: const [
        ChatTurn(
          id: 'old-turn',
          userText: 'History question',
          assistantText: 'History answer',
          status: ChatTurnStatus.complete,
        ),
      ],
    );
    sessions.records['b'] = ChatSessionSnapshot(
      id: 'b',
      character: _card,
      opening: '',
      createdAt: date,
      updatedAt: date,
      revision: 1,
      turns: const [],
    );
    model = ChatViewModel(
      connections: connections,
      generation: generation,
      sessions: sessions,
      checkpointInterval: const Duration(minutes: 1),
      nativePluginPrompts: () {
        nativeReads++;
        return ['Private prompt'];
      },
      nativePluginInjections: () {
        nativeReads++;
        return [];
      },
      consumeNativePluginEphemeral: (_) => onceConsumption++,
    );
    await model.ready;
    model.openSession('a');
    expect(await model.flush(), isTrue);
    host = ChatCardGenerationHost(
      chat: model,
      isAuthorized: () => authorized,
      confirm: (proposal, {required isCurrent, required revoked}) {
        proposals.add(proposal);
        checks.add(isCurrent);
        revocations.add(revoked);
        return confirm(proposal, isCurrent: isCurrent, revoked: revoked);
      },
    );
  }

  _Request start({
    String method = 'generate.start',
    Map<String, Object?> config = const {},
    String document = 'a',
    String frame = 'frame',
    List<Object?> injectedPrompts = const [],
    bool revokeBeforeDispatch = false,
  }) => _dispatch(
    method,
    {'config': config, 'injectedPrompts': injectedPrompts},
    document: document,
    frame: frame,
    revokeBeforeDispatch: revokeBeforeDispatch,
  );

  _Request cancel(String id, {String document = 'a', String frame = 'frame'}) =>
      _dispatch(
        'generate.cancel',
        {'generation_id': id},
        document: document,
        frame: frame,
      );

  _Request _dispatch(
    String method,
    Map<String, Object?> params, {
    required String document,
    required String frame,
    bool revokeBeforeDispatch = false,
  }) {
    final call = _Request();
    final id = ++sequence;
    call.identity = (
      sessionId: 'native-session',
      epoch: 1,
      generation: 1,
      frameId: frame,
      documentUrl: 'https://fixture.invalid/$document',
      revision: 1,
      requestId: id,
      requestLeaseId: id.toRadixString(16).padLeft(48, '0'),
      documentLeaseId: document.padLeft(48, '0'),
    );
    call.rpc = leases.run(
      call.identity,
      isCurrent: () => true,
      dispatch: (lease) {
        call.lease = lease;
        if (revokeBeforeDispatch) revoke(call);
        call.work = host.dispatch(method, params, lease: lease);
        unawaited(call.work.then<void>((_) {}, onError: (Object _) {}));
        return call.work;
      },
    );
    unawaited(call.rpc.then<void>((_) {}, onError: (Object _) {}));
    requests.add(call);
    return call;
  }

  Completer<bool> holdConfirmation() {
    final gate = Completer<bool>();
    confirmationGates.add(gate);
    confirm = (_, {required isCurrent, required revoked}) => gate.future;
    return gate;
  }

  Completer<void> holdSave() {
    final gate = Completer<void>();
    saveGates.add(gate);
    sessions.saveBarrier = gate.future;
    return gate;
  }

  Completer<ModelConfiguration> holdRoute() {
    final gate = Completer<ModelConfiguration>();
    routeGates.add(gate);
    connections.configurationLoadBarrier = gate.future;
    return gate;
  }

  void expire() => now += const Duration(seconds: 31);
  void revoke(_Request request) =>
      leases.revoke(request.identity, CompatibilityScriptRevocation.cancelled);

  Future<void> dispose() async {
    host.close();
    leases.revokeAll(CompatibilityScriptRevocation.closed);
    sessions.failSave = false;
    for (final gate in confirmationGates) {
      if (!gate.isCompleted) gate.complete(false);
    }
    for (final gate in saveGates) {
      if (!gate.isCompleted) gate.complete();
    }
    for (final gate in routeGates) {
      if (!gate.isCompleted) gate.complete(connections.configuration);
    }
    for (final request in requests) {
      await request.rpc.then<void>((_) {}, onError: (Object _) {});
      await request.work.then<void>((_) {}, onError: (Object _) {});
    }
    model.dispose();
    await model.flush();
    await generation.dispose();
  }
}
