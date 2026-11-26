// 覆盖授权生成分发的 flush、raw 历史隔离、真实流与取消边界。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_service.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_adapter.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_dispatcher.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_host.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';

import '../../../../support/memory_chat_generation_repository.dart';

const _reference = ModelReference(providerId: 'local', modelId: 'frozen');
const _connection = ModelConnection(
  baseUrl: 'https://selected.invalid/v1',
  apiKey: 'private-key',
  modelId: 'frozen',
);

ModelExecutionPlan _plan() => ModelExecutionPlan(
  target: const DirectModelTarget(_reference),
  strategy: ModelRoutingStrategy.manual,
  candidates: const [ModelExecutionCandidate(reference: _reference, connection: _connection)],
);

final class _Host implements KernelGenerationHost {
  _Host(this.history);

  final List<ChatMessage> history;
  KernelGenerationScope? scope;
  bool active = true;
  bool? lastIncludedHistory;
  int? lastRevision;
  int resolves = 0;

  @override
  bool isCurrent(KernelGenerationScope value) => active && identical(value, scope);

  @override
  Future<KernelGenerationInput?> resolveGeneration({
    required KernelGenerationScope scope,
    required int revision,
    required bool includeHistory,
    required KernelWriteLease lease,
  }) async {
    lease.check();
    if (!isCurrent(scope)) {
      return null;
    }
    resolves++;
    lastIncludedHistory = includeHistory;
    lastRevision = revision;
    return KernelGenerationInput(
      revision: revision,
      plan: _plan(),
      messages: includeHistory ? history : const [],
    );
  }
}

Future<void> _until(bool Function() condition) async {
  for (var attempt = 0; attempt < 30 && !condition(); attempt++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late MemoryChatGenerationRepository repository;

  setUp(() {
    repository = MemoryChatGenerationRepository();
  });

  tearDown(() async {
    await repository.dispose();
  });

  test('generation input freezes the selected route and nested request maps', () {
    final headers = <String, String>{'X-Route': 'selected'};
    final nested = <String, Object?>{'values': <Object?>['selected']};
    final extraBody = <String, Object?>{'nested': nested};
    final plan = ModelExecutionPlan(
      target: const DirectModelTarget(_reference),
      strategy: ModelRoutingStrategy.manual,
      candidates: [
        ModelExecutionCandidate(
          reference: _reference,
          connection: ModelConnection(
            baseUrl: 'https://selected.invalid/v1',
            apiKey: 'private-key',
            modelId: 'frozen',
            headers: headers,
            extraBody: extraBody,
          ),
        ),
      ],
    );
    final input = KernelGenerationInput(
      revision: 4,
      plan: plan,
      messages: const [],
    );

    headers['X-Route'] = 'changed';
    extraBody['later'] = true;
    (nested['values'] as List<Object?>)[0] = 'changed';

    final frozen = input.plan.candidates.single.connection;
    expect(frozen.headers['X-Route'], 'selected');
    expect(frozen.extraBody.containsKey('later'), isFalse);
    expect(
      ((frozen.extraBody['nested'] as Map)['values'] as List).single,
      'selected',
    );
    expect(() => frozen.headers['X-Route'] = 'write', throwsUnsupportedError);
    expect(
      () => ((frozen.extraBody['nested'] as Map)['values'] as List)[0] = 'write',
      throwsUnsupportedError,
    );
  });

  test('raw generation waits for one flush and never asks for history', () async {
    var flushes = 0;
    final host = _Host(const [
      ChatMessage(role: ChatMessageRole.assistant, content: 'secret history'),
    ]);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (lease) async {
        flushes++;
        lease.check();
        return 12;
      },
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.startRaw({
      'ordered_prompts': [
        {'id': 'prompt', 'role': 'user', 'content': 'raw question'},
      ],
    }, onEvent: events.add);

    await _until(() => repository.calls.isNotEmpty);
    expect(id, matches(RegExp(r'^[0-9a-f]{48}$')));
    expect(flushes, 1);
    expect(host.lastIncludedHistory, isFalse);
    expect(host.lastRevision, 12);
    expect(repository.calls.single.messages.map((message) => message.content), ['raw question']);

    repository.calls.single.text('real ');
    repository.calls.single.text('answer');
    repository.calls.single.finish();
    expect(await dispatcher.result(id), 'real answer');
    expect(events.map((event) => event['kind']), [
      'started', 'delta', 'delta', 'completed', 'ended',
    ]);
    expect(events.last['text'], 'real answer');
    expect(events.map((event) => event['sequence']), [0, 1, 2, 3, 4]);
    expect(events.every((event) => event['generation_id'] == id), isTrue);
  });

  test('flush failure emits one sanitized terminal lifecycle and never resolves a route', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) => Future<int>.error(StateError('secret transport detail')),
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {}, onEvent: events.add);

    expect(await dispatcher.result(id), isNull);
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
    expect(events.map((event) => event['kind']), ['failed', 'ended']);
    expect(events.first['failure'], 'request');
    expect(events.toString(), isNot(contains('secret transport detail')));
  });

  test('stop cancels a pending flush lease before route resolution', () async {
    final gate = Completer<int>();
    final flushStarted = Completer<KernelWriteLease>();
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (lease) {
        flushStarted.complete(lease);
        return gate.future;
      },
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {}, onEvent: events.add);
    final lease = await flushStarted.future;

    expect(dispatcher.stop(id), isTrue);
    expect(lease.isCurrent, isFalse);
    expect(dispatcher.stop(id), isFalse);
    gate.complete(8);
    expect(await dispatcher.result(id), isNull);
    expect(host.resolves, 0);
    expect(events.map((event) => event['kind']), ['stopped', 'ended']);
  });

  test('result waits for completion while flush is still pending', () async {
    final gate = Completer<int>();
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) => gate.future,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final id = dispatcher.start(const {'user_input': 'question'});
    var settled = false;
    final result = dispatcher.result(id).then((value) {
      settled = true;
      return value;
    });
    await Future<void>.delayed(Duration.zero);
    expect(settled, isFalse);
    gate.complete(1);
    await _until(() => repository.calls.isNotEmpty);
    repository.calls.single.text('after flush');
    repository.calls.single.finish();
    expect(await result, 'after flush');
  });

  test('accepted request freezes registered injection before later uninject', () async {
    final gate = Completer<int>();
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) => gate.future,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    dispatcher.injectPrompts(dispatcher.targetTurnId, const [
      ChatPromptInjection(id: 'registered', role: ChatMessageRole.system, content: 'frozen'),
    ]);
    final id = dispatcher.startRaw(const {'user_input': 'question'});
    expect(dispatcher.uninject(dispatcher.targetTurnId, 'registered'), isTrue);
    gate.complete(1);
    await _until(() => repository.calls.isNotEmpty);
    expect(repository.calls.single.messages.map((message) => message.content), ['question', 'frozen']);
    repository.calls.single.text('answer');
    repository.calls.single.finish();
    expect(await dispatcher.result(id), 'answer');
  });

  test('same visible scope identifiers cannot authorize a different capability object', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = KernelGenerationScope(
      sessionId: scope.sessionId,
      frameId: scope.frameId,
      epoch: scope.epoch,
      capability: Object(),
      targetTurnId: scope.targetTurnId,
    );
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 0,
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    expect(() => dispatcher.start(const {}), throwsA(isA<Exception>()));
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
  });

  test('signals arriving after the granted scope expires are not forwarded', () async {
    final host = _Host(const [
      ChatMessage(role: ChatMessageRole.user, content: 'question'),
    ]);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 1,
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {}, onEvent: events.add);
    await _until(() => repository.calls.isNotEmpty);
    expect(events.map((event) => event['kind']), ['started']);

    host.active = false;
    repository.calls.single.text('must not cross the revoked scope');
    expect(await dispatcher.result(id), isNull);
    expect(events.map((event) => event['kind']), ['started']);
  });

  test('one-shot injection is consumed by this dispatcher turn only', () async {
    final host = _Host(const [
      ChatMessage(role: ChatMessageRole.user, content: 'question'),
    ]);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 3,
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    dispatcher.injectPrompts(dispatcher.targetTurnId, const [
      ChatPromptInjection(
        id: 'owned', role: ChatMessageRole.system, content: 'scoped addition', once: true,
      ),
    ]);
    expect(
      () => dispatcher.uninject('foreign-turn', 'owned'),
      throwsA(isA<Exception>()),
    );
    final id = dispatcher.start(const {});
    await _until(() => repository.calls.isNotEmpty);
    expect(repository.calls.single.messages.map((message) => message.content), [
      'question', 'scoped addition',
    ]);
    expect(dispatcher.uninject(dispatcher.targetTurnId, 'owned'), isFalse);
    expect(dispatcher.stop(id), isTrue);
    expect(await dispatcher.result(id), isNull);
    expect(dispatcher.uninject(dispatcher.targetTurnId, 'owned'), isFalse);
  });

  test('restricted raw mode rejects an internal assembled-history marker before flush', () async {
    var flushes = 0;
    final host = _Host(const [
      ChatMessage(role: ChatMessageRole.user, content: 'explicit history'),
    ]);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async { flushes++; return 0; },
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    expect(() => dispatcher.startRaw({
      'ordered_prompts': [
        {'id': 'history', 'history': true},
      ],
    }), throwsA(isA<Exception>()));
    expect(flushes, 0);
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
  });

  test('public chat_history cannot masquerade as an assembled preset', () async {
    final host = _Host(const [
      ChatMessage(role: ChatMessageRole.user, content: 'requested history'),
    ]);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 1,
    );
    final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    for (final method in ['tavern.generation.start', 'tavern.generation.startRaw']) {
      await expectLater(adapter.invoke(method, {
        'config': {'ordered_prompts': ['chat_history']},
      }), throwsA(isA<Exception>()));
    }
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
  });

  test('adapter enforces the narrow method and injection schemas', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (lease) async { lease.check(); return 9; },
    );
    final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    expect(await adapter.invoke('tavern.generation.injectPrompts', {
      'prompts': <Object?>[
        <String, Object?>{
          'id': 'adapter-prompt',
          'role': 'system',
          'content': 'scoped',
          'position': 'in_chat',
        },
      ],
      'once': true,
    }), isTrue);
    expect(await adapter.invoke('tavern.generation.uninjectPrompts', {
      'id': 'adapter-prompt',
    }), isTrue);
    await expectLater(adapter.invoke('tavern.generation.injectPrompts', {
      'prompts': <Object?>[
        <String, Object?>{
          'role': 'user', 'content': 'no script ID', 'position': 'in_chat',
        },
      ],
      'once': true,
    }), throwsA(isA<Exception>()));
    await expectLater(
      adapter.invoke('tavern.generation.injectPrompts', {
        'prompts': <Object?>[
          <String, Object?>{
            'id': 'bad', 'role': 'system', 'content': 'x', 'position': 'in_chat', 'url': 'x',
          },
        ],
        'once': false,
      }),
      throwsA(isA<Exception>()),
    );
    // Public uninject is an idempotent synchronous void operation.
    expect(await adapter.invoke('tavern.generation.uninjectPrompts', {'id': 'adapter-prompt'}), isTrue);
    final generationId = await adapter.invoke('tavern.generation.startRaw', {
        'config': {
          'ordered_prompts': [
            {'role': 'user', 'content': 'question'},
          ],
        },
      }) as String;
    await _until(() => repository.calls.isNotEmpty);
    expect(host.lastIncludedHistory, isFalse);
    expect(repository.calls.single.messages.map((message) => message.content), ['question']);
    repository.calls.single.text('raw answer');
    repository.calls.single.finish();
    expect(await adapter.invoke('tavern.generation.result', {
      'generationId': generationId,
    }), 'raw answer');
  });

  test('public injection and raw role prompt receive host IDs at the adapter boundary', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 4,
    );
    final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    final injected = <String, Object?>{
      'id': 'public id with spaces',
      'role': 'system', 'content': 'public shape',
      'position': 'in_chat', 'depth': 1,
    };
    expect(await adapter.invoke('tavern.generation.injectPrompts', {
      'prompts': <Object?>[
        injected,
      ],
      'once': false,
    }), isTrue);
    final id = await adapter.invoke('tavern.generation.startRaw', {
      'config': {
        'ordered_prompts': <Object?>[
          <String, Object?>{'role': 'system', 'content': 'role prompt'},
        ],
      },
    }) as String;
    await _until(() => repository.calls.isNotEmpty);
    expect(host.lastIncludedHistory, isFalse);
    expect(repository.calls.single.messages.map((message) => message.content), [
      'public shape', 'role prompt',
    ]);
    expect(repository.calls.single.messages.length, 2);
    expect(dispatcher.stop(id), isTrue);
    expect(await adapter.invoke('tavern.generation.result', {'generationId': id}), isNull);
  });

  test('public generate injects need no private id and custom API secrets are rejected', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 5,
    );
    final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });

    final id = await adapter.invoke('tavern.generation.startRaw', {
      'config': {
        'ordered_prompts': ['user_input'],
        'user_input': 'public question',
        'injects': <Object?>[
          <String, Object?>{
            'role': 'system', 'content': 'public note',
            'position': 'in_chat', 'depth': 0,
          },
        ],
      },
    }) as String;
    await _until(() => repository.calls.isNotEmpty);
    expect(repository.calls.single.messages.map((message) => message.content), [
      'public question', 'public note',
    ]);
    repository.calls.single.text('answer');
    repository.calls.single.finish();
    expect(await adapter.invoke('tavern.generation.result', {'generationId': id}), 'answer');

    await expectLater(
      adapter.invoke('tavern.generation.start', {
        'config': {
          'custom_api': {'api_key': 'must never be accepted'},
        },
      }),
      throwsA(isA<Exception>()),
    );
  });

  test('scope revocation freezes cancellation without late lifecycle delivery', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 1,
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {'user_input': 'question'}, onEvent: events.add);
    await _until(() => repository.calls.isNotEmpty);
    host.active = false;
    expect(dispatcher.stop(id), isTrue);
    expect(await dispatcher.result(id), isNull);
    expect(events.map((event) => event['kind']), ['started']);
  });

  test('stop after scope revocation cancels locally without stopped or ended packets', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final events = <String>[];
    final id = dispatcher.start(const {'user_input': 'question'}, onEvent: (event) => events.add(event['kind']! as String));
    await _until(() => repository.calls.isNotEmpty);
    host.active = false;
    expect(dispatcher.stop(id), isTrue);
    expect(await dispatcher.result(id), isNull);
    expect(events, ['started']);
    expect(repository.calls.single.cancellations, greaterThan(0));
  });

  test('stopped generations release active slots before result is requested', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope,
      host: host,
      generations: service,
      flush: (_) async => 1,
    );
    addTearDown(() {
      dispatcher.dispose();
      service.dispose();
    });
    final ids = <String>[];
    for (var index = 0; index < ChatGenerationService.maxConcurrent + 1; index++) {
      final id = dispatcher.start(const {'user_input': 'question'});
      ids.add(id);
      expect(dispatcher.stop(id), isTrue);
      // Drain the cancelled flush continuation without fetching a receipt.
      await Future<void>.delayed(Duration.zero);
    }
    for (final id in ids) {
      expect(await dispatcher.result(id), isNull);
    }
  });

  test('never settling cancelled preparations remain bounded independently of results', () async {
    final gate = Completer<int>();
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) => gate.future,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final ids = <String>[];
    for (var index = 0; index < ChatGenerationService.maxConcurrent; index++) {
      final id = dispatcher.start(const {'user_input': 'question'});
      ids.add(id);
      expect(dispatcher.stop(id), isTrue);
    }
    expect(
      () => dispatcher.start(const {'user_input': 'question'}),
      throwsA(isA<Exception>()),
    );
    for (final id in ids) {
      expect(await dispatcher.result(id), isNull);
    }
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
    gate.complete(1);
  });

  test('completed jobs do not occupy active slots and receipts evict at their count bound', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final ids = <String>[];
    final ended = <String>{};
    final count = ChatGenerationService.maxConcurrent * 4 + 1;
    for (var index = 0; index < count; index++) {
      final id = dispatcher.start(const {'user_input': 'question'}, onEvent: (event) {
        if (event['kind'] == 'ended') {
          ended.add(event['generation_id']! as String);
        }
      });
      ids.add(id);
      await _until(() => repository.calls.length == index + 1);
      expect(repository.calls.length, index + 1);
      repository.calls.last.text('answer $index');
      repository.calls.last.finish();
      await _until(() => ended.contains(id));
      expect(ended, contains(id));
      // Allow the managed result continuation to settle, without fetching it.
      await Future<void>.delayed(Duration.zero);
    }
    expect(await dispatcher.result(ids.first), isNull);
    for (var index = 1; index < ids.length; index++) {
      expect(await dispatcher.result(ids[index]), 'answer $index');
      expect(await dispatcher.result(ids[index]), isNull);
    }
  });

  testWidgets('unclaimed completion receipts expire after two minutes', (tester) async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final id = dispatcher.start(const {'user_input': 'question'});
    await tester.pump();
    expect(repository.calls, hasLength(1));
    repository.calls.single.text('unclaimed');
    repository.calls.single.finish();
    await tester.pump();
    await tester.pump(const Duration(minutes: 2, seconds: 1));
    expect(await dispatcher.result(id), isNull);
    final next = dispatcher.start(const {});
    expect(dispatcher.stop(next), isTrue);
    expect(await dispatcher.result(next), isNull);
  });

  test('dispose revokes pending flush synchronously and result never waits for it', () async {
    final gate = Completer<int>();
    KernelWriteLease? flushLease;
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service,
      flush: (lease) { flushLease = lease; return gate.future; },
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {}, onEvent: events.add);
    final result = dispatcher.result(id);
    dispatcher.dispose();
    expect(flushLease?.isCurrent, isFalse);
    expect(await result, isNull);
    expect(events, isEmpty);
    gate.complete(2);
    await Future<void>.delayed(Duration.zero);
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
    expect(events, isEmpty);
  });

  test('listener rejection cancels during streaming before another model result', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final events = <String>[];
    final id = dispatcher.start(const {'user_input': 'question'}, onEvent: (event) {
      events.add(event['kind']! as String);
      if (event['kind'] == 'delta') {
        throw StateError('listener must not escape');
      }
    });
    await _until(() => repository.calls.isNotEmpty);
    repository.calls.single.text('partial');
    expect(await dispatcher.result(id), isNull);
    expect(repository.calls.single.cancellations, greaterThan(0));
    repository.calls.single.text('late');
    repository.calls.single.finish();
    await Future<void>.delayed(Duration.zero);
    expect(events, ['started', 'delta']);
  });

  test('reentrant stop during terminal delivery does not duplicate a terminal or ended', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final events = <Map<String, Object?>>[];
    final id = dispatcher.start(const {'user_input': 'question'}, onEvent: (event) {
      events.add(event);
      if (event['kind'] == 'completed') {
        dispatcher.stop(event['generation_id']! as String);
      }
    });
    await _until(() => repository.calls.isNotEmpty);
    repository.calls.single.text('done');
    repository.calls.single.finish();
    expect(await dispatcher.result(id), isNull);
    expect(events.map((event) => event['kind']), ['started', 'delta', 'completed', 'ended']);
    expect(events.last['text'], 'done');
  });

  test('dispose inside a callback prevents further lifecycle delivery', () async {
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service, flush: (_) async => 1,
    );
    addTearDown(() { dispatcher.dispose(); service.dispose(); });
    final events = <String>[];
    final id = dispatcher.start(const {'user_input': 'question'}, onEvent: (event) {
      events.add(event['kind']! as String);
      dispatcher.dispose();
    });
    expect(await dispatcher.result(id), isNull);
    expect(events, ['started']);
    expect(repository.calls, isEmpty);
  });

  test('overcapacity and invalid public configs fail before flush and model calls', () async {
    var flushes = 0;
    final pendingFlush = Completer<int>();
    final host = _Host(const []);
    final scope = KernelGenerationScope(
      sessionId: 'session', frameId: 'frame', epoch: 1,
      capability: Object(), targetTurnId: 'turn',
    );
    host.scope = scope;
    final service = ChatGenerationService(repository);
    final dispatcher = KernelGenerationDispatcher(
      scope: scope, host: host, generations: service,
      flush: (_) { flushes++; return pendingFlush.future; },
    );
    final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
    addTearDown(() { adapter.dispose(); service.dispose(); });
    final invalidConfigs = <Map<String, Object?>>[
      {'generation_id': 'script-chosen'},
      {'ordered_prompts': ['user_input']},
      {'user_input': 'lost', 'ordered_prompts': <Object?>[]},
      {'ordered_prompts': ['char_description']},
      {'ordered_prompts': [{'id': 'private', 'role': 'user', 'content': 'private'}]},
      {'user_input': List.filled(100000, '界').join()},
      {'injects': List.filled(257, {'role': 'system', 'content': 'x', 'position': 'in_chat'})},
      for (final field in ['url', 'apiurl', 'model', 'api_key', 'key', 'headers', 'header'])
        {'custom_api': {field: 'secret'}},
      for (final field in ['filter', 'should_scan'])
        {'injects': [{'role': 'system', 'content': 'x', 'position': 'in_chat', field: true}]},
      {'injects': [{'role': 'system', 'content': 'x', 'position': 'none'}]},
    ];
    for (final config in invalidConfigs) {
      await expectLater(adapter.invoke('tavern.generation.start', {'config': config}), throwsA(isA<Exception>()));
    }
    expect(flushes, 0);
    final ids = <String>[];
    for (var index = 0; index < ChatGenerationService.maxConcurrent; index++) {
      ids.add(await adapter.invoke('tavern.generation.start', {'config': <String, Object?>{}}) as String);
    }
    await expectLater(adapter.invoke('tavern.generation.start', {'config': <String, Object?>{}}), throwsA(isA<Exception>()));
    expect(flushes, ChatGenerationService.maxConcurrent);
    expect(host.resolves, 0);
    expect(repository.calls, isEmpty);
    for (final id in ids) {
      expect(dispatcher.stop(id), isTrue);
      expect(await dispatcher.result(id), isNull);
    }
    pendingFlush.complete(0);
  });

  test('same public prompt ID and generation calls are isolated by frame grants', () async {
    final service = ChatGenerationService(repository);
    final dispatchers = <KernelGenerationDispatcher>[];
    final adapters = <KernelGenerationAdapter>[];
    for (var frame = 0; frame < 2; frame++) {
      final host = _Host(const []);
      final scope = KernelGenerationScope(
        sessionId: 'session', frameId: 'frame$frame', epoch: 1,
        capability: Object(), targetTurnId: 'same-visible-turn',
      );
      host.scope = scope;
      final dispatcher = KernelGenerationDispatcher(
        scope: scope, host: host, generations: service, flush: (_) async => 1,
      );
      dispatchers.add(dispatcher);
      final adapter = KernelGenerationAdapter(dispatcher: dispatcher);
      adapters.add(adapter);
      await adapter.invoke('tavern.generation.injectPrompts', {
        'prompts': [{'id': 'shared', 'role': 'system', 'content': 'frame$frame', 'position': 'in_chat', 'depth': 0}],
        'once': false,
      });
    }
    addTearDown(() {
      for (final adapter in adapters) { adapter.dispose(); }
      service.dispose();
    });
    final firstOwned = dispatchers.first.registeredInjectionIds.single;
    final secondOwned = dispatchers.last.registeredInjectionIds.single;
    expect(firstOwned, matches(RegExp(r'^host:[0-9a-f]{48}$')));
    expect(firstOwned, isNot(secondOwned));
    final firstId = dispatchers.first.startRaw(const {'user_input': 'question'});
    await _until(() => repository.calls.isNotEmpty);
    expect(dispatchers.last.stop(firstId), isFalse);
    expect(await dispatchers.last.result(firstId), isNull);
    expect(repository.calls.single.messages.map((message) => message.content), ['question', 'frame0']);
    await adapters.first.invoke('tavern.generation.uninjectPrompts', {'id': 'shared'});
    expect(dispatchers.first.registeredInjectionIds, isEmpty);
    expect(dispatchers.last.registeredInjectionIds, {secondOwned});
    dispatchers.first.stop(firstId);
    expect(await dispatchers.first.result(firstId), isNull);
  });
}
