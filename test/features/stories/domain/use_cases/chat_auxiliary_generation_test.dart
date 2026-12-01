// 验证辅助生成的保存屏障、冻结输入、授权撤销与公开失败分类。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/use_cases/chat_auxiliary_generation.dart';
import 'package:nyx/features/stories/domain/models/chat_auxiliary_generation_input.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

import '../../../../support/memory_chat_generation_repository.dart';

const _raw = ChatMessage(role: ChatMessageRole.user, content: 'approved raw');
const _history = ChatMessage(
  role: ChatMessageRole.system,
  content: 'trusted session prompt',
);
const _reference = ModelReference(providerId: 'test', modelId: 'test-model');
final _plan = ModelExecutionPlan(
  target: const DirectModelTarget(_reference),
  strategy: ModelRoutingStrategy.manual,
  candidates: const [
    ModelExecutionCandidate(
      reference: _reference,
      connection: ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'fixture',
        modelId: 'test-model',
      ),
    ),
  ],
);

ChatAuxiliaryGenerationInput _input({
  int revision = 7,
  List<ChatMessage> messages = const [],
}) => ChatAuxiliaryGenerationInput(
  revision: revision,
  plan: _plan,
  messages: messages,
);

Matcher _fails(ChatFailureKind kind) => throwsA(
  isA<ChatFailure>().having((failure) => failure.kind, 'kind', kind),
);

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 80 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

void main() {
  late MemoryChatGenerationRepository repository;
  setUp(() => repository = MemoryChatGenerationRepository());
  tearDown(() => repository.dispose());

  test('failed save never prepares prompts or starts transport', () async {
    var prepared = false;
    final job = ChatAuxiliaryGeneration(
      repository: repository,
      revision: 7,
      isAuthorized: () => true,
      flush: () async => false,
      prepare: () async {
        prepared = true;
        return _input();
      },
      rawMessages: const [_raw],
    );
    await expectLater(job.run(), _fails(ChatFailureKind.interrupted));
    expect(prepared, isFalse);
    expect(repository.calls, isEmpty);
  });

  test('authority is rechecked after the awaited save', () async {
    final save = Completer<bool>();
    var current = true;
    var prepared = false;
    final job = ChatAuxiliaryGeneration(
      repository: repository,
      revision: 7,
      isAuthorized: () => current,
      flush: () => save.future,
      prepare: () async {
        prepared = true;
        return _input();
      },
      rawMessages: const [_raw],
    );
    final result = expectLater(job.run(), _fails(ChatFailureKind.interrupted));
    current = false;
    save.complete(true);
    await result;
    expect(prepared, isFalse);
    expect(repository.calls, isEmpty);
  });

  test('cancel settles immediately while pending preparation stays tracked', () async {
    final prepared = Completer<ChatAuxiliaryGenerationInput>();
    var preparing = false;
    final job = ChatAuxiliaryGeneration(
      repository: repository,
      revision: 7,
      isAuthorized: () => true,
      flush: () async => true,
      prepare: () {
        preparing = true;
        return prepared.future;
      },
      rawMessages: const [_raw],
    );
    final work = job.run();
    final result = expectLater(job.settle(work), _fails(ChatFailureKind.interrupted));
    final actual = expectLater(work, _fails(ChatFailureKind.interrupted));
    await _until(() => preparing);
    job.cancel();
    await result;
    expect(prepared.isCompleted, isFalse);
    prepared.complete(_input());
    await actual;
    expect(repository.calls, isEmpty);
  });

  test('raw order is frozen and only text deltas reach the observer', () async {
    final prompts = [_history, _raw];
    final deltas = <String>[];
    final job = ChatAuxiliaryGeneration(
      repository: repository,
      revision: 7,
      isAuthorized: () => true,
      flush: () async => true,
      prepare: () async => _input(),
      rawMessages: prompts,
    );
    prompts.clear();
    final result = job.run(onDelta: deltas.add);
    await _until(() => repository.calls.isNotEmpty);
    final call = repository.calls.single;
    expect(call.messages.map((m) => (m.role, m.content)), [
      (ChatMessageRole.system, _history.content),
      (ChatMessageRole.user, _raw.content),
    ]);
    call.reasoning('private reasoning');
    call.text('first');
    call.text(' second');
    call.finish();
    expect(await result, 'first second');
    expect(deltas, ['first', ' second']);
  });

  test('template input is frozen and authorization loss rejects partial text', () async {
    final messages = [_history, _raw];
    final input = _input(messages: messages);
    messages.clear();
    var current = true;
    final deltas = <String>[];
    final job = ChatAuxiliaryGeneration(
      repository: repository,
      revision: 7,
      isAuthorized: () => current,
      flush: () async => true,
      prepare: () async => input,
    );
    final result = expectLater(
      job.run(onDelta: deltas.add),
      _fails(ChatFailureKind.interrupted),
    );
    await _until(() => repository.calls.isNotEmpty);
    final call = repository.calls.single;
    expect(call.messages.map((m) => m.content), [_history.content, _raw.content]);
    call.text('accepted');
    await _until(() => deltas.isNotEmpty);
    current = false;
    call.text('late');
    call.finish();
    await result;
    expect(deltas, ['accepted']);
    expect(call.cancellations, greaterThan(0));
  });

  for (final reason in [ChatFinishReason.length, ChatFinishReason.contentFilter]) {
    test('non-stop completion $reason rejects its partial text', () async {
      final job = ChatAuxiliaryGeneration(
        repository: repository,
        revision: 7,
        isAuthorized: () => true,
        flush: () async => true,
        prepare: () async => _input(),
        rawMessages: const [_raw],
      );
      final result = expectLater(
        job.run(),
        _fails(reason == ChatFinishReason.length
            ? ChatFailureKind.length
            : ChatFailureKind.contentFilter),
      );
      await _until(() => repository.calls.isNotEmpty);
      repository.calls.single.text('partial');
      repository.calls.single.finish(reason);
      await result;
    });
  }

  test('stale revision and mixed raw/template inputs never start transport', () async {
    for (final input in [_input(revision: 8), _input(messages: const [_history])]) {
      final job = ChatAuxiliaryGeneration(
        repository: repository,
        revision: 7,
        isAuthorized: () => true,
        flush: () async => true,
        prepare: () async => input,
        rawMessages: const [_raw],
      );
      await expectLater(job.run(), _fails(ChatFailureKind.interrupted));
    }
    expect(repository.calls, isEmpty);
  });
}
