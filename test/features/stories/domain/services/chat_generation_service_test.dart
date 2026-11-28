// 以录制 HTTP 响应和可控迟到流覆盖真实生成、单轮注入、并发隔离及安全取消。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_signal.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_service.dart';

import '../../../../support/memory_chat_generation_repository.dart';

const _messages = [ChatMessage(role: ChatMessageRole.user, content: 'question')];
const _reference = ModelReference(providerId: 'selected', modelId: 'selected-model');
const _connection = ModelConnection(
  baseUrl: 'https://selected.invalid/v1', apiKey: 'private-key', modelId: 'selected-model',
);
ModelExecutionPlan _plan() => ModelExecutionPlan(
  target: const DirectModelTarget(_reference),
  strategy: ModelRoutingStrategy.manual,
  candidates: const [ModelExecutionCandidate(reference: _reference, connection: _connection)],
);

ChatManagedGeneration _start(
  ChatGenerationService service, {
  String target = 'turn',
  List<ChatMessage> messages = _messages,
  ChatGenerationRequest? request,
  bool Function()? isCurrent,
}) => service.start(
  targetTurnId: target,
  plan: _plan(),
  messages: messages,
  isCurrent: isCurrent ?? () => true,
  onAttempts: (_) {},
  request: request,
);

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('raw prompt transport excludes oversized unused host history', () async {
    final recorded = <http.Request>[];
    final service = ChatGenerationService(HttpChatGenerationRepository(
      clientFactory: () => MockClient((request) async {
        recorded.add(request);
        return http.Response(
          'data: {"choices":[{"delta":{"content":"raw answer"},"finish_reason":"stop"}]}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    ));
    addTearDown(service.dispose);
    final generation = _start(service,
      messages: List.filled(
        ChatGenerationPromptPlanner.maxAssembledMessages + 1,
        ChatMessage(role: ChatMessageRole.assistant,
            content: 'h' * (ChatGenerationPromptPlanner.maxAssembledBytes + 1)),
      ),
      request: ChatGenerationRequest(orderedPrompts: const [
        ChatOrderedPrompt(id: 'raw', role: ChatMessageRole.user, content: 'raw question'),
      ]),
    );
    final signals = await generation.signals.toList();
    expect((await generation.result).text, 'raw answer');
    expect(signals.last.kind, ChatGenerationSignalKind.ended);
    final body = jsonDecode(recorded.single.body) as Map<String, dynamic>;
    expect(body['messages'], [{'role': 'user', 'content': 'raw question'}]);
  });

  test('external combined injection overflow and trusted overflow keep once reservations', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    service.injections.inject('turn', const [
      ChatPromptInjection(id: 'reserved', role: ChatMessageRole.user, content: 'once', once: true),
    ]);
    final tooLarge = isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    );
    expect(() => _start(service, request: ChatGenerationRequest(injects: [
      for (var i = 0; i < 256; i++)
        ChatPromptInjection(id: 'inline-$i', role: ChatMessageRole.user, content: ''),
    ])), throwsA(tooLarge));
    expect(() => _start(service, messages: [
      ChatMessage(role: ChatMessageRole.user,
          content: 'h' * (ChatGenerationPromptPlanner.maxAssembledBytes + 1)),
    ]), throwsA(tooLarge));
    expect(service.injections.snapshot('turn').map((injection) => injection.id), ['reserved']);
    expect(transport.calls, isEmpty);
    service.dispose();
    await transport.dispose();
  });

  test('concurrency is bounded and disposing settles every reserved generation', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final generations = [for (var i = 0; i < ChatGenerationService.maxConcurrent; i++) _start(service)];
    expect(generations.map((generation) => generation.id).toSet(), hasLength(ChatGenerationService.maxConcurrent));
    expect(() => _start(service), throwsA(isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    )));
    service.dispose();
    service.dispose();
    for (final generation in generations) {
      expect((await generation.result).kind, ChatGenerationResultKind.stopped);
      await generation.signals.drain<void>();
    }
    expect(() => _start(service), throwsA(isA<ChatFailure>()));
    expect(transport.calls, isEmpty);
    await transport.dispose();
  });

  test('custom sampling merges with frozen host defaults without changing route', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final plan = _plan();
    final generation = service.start(
      targetTurnId: 'turn', plan: plan, messages: _messages,
      isCurrent: () => true, onAttempts: (_) {},
      sampling: const SamplingParameters(temperature: 0.7, topP: 0.8, maxTokens: 100),
      request: ChatGenerationRequest(customApi: const ChatCustomApiOptions(
        sampling: SamplingParameters(temperature: 0.2, omitMaxTokens: true),
      )),
    );
    final done = generation.signals.toList();
    await _tick();
    final call = transport.calls.single;
    // 执行计划冻结连接副本；传输必须使用该候选并保留原始路由字段。
    expect(plan.candidates.single.reference, _reference);
    expect(call.connection, same(plan.candidates.single.connection));
    expect(call.connection, isNot(same(_connection)));
    expect(call.connection.baseUrl, _connection.baseUrl);
    expect(call.connection.apiKey, _connection.apiKey);
    expect(call.connection.modelId, _connection.modelId);
    expect(call.connection.headers, _connection.headers);
    expect(call.connection.extraBody, _connection.extraBody);
    expect(call.connection.protocol, _connection.protocol);
    expect(call.connection.reasoningEffort, _connection.reasoningEffort);
    expect(call.connection.thinkingMode, _connection.thinkingMode);
    expect(call.sampling.temperature, 0.2);
    expect(call.sampling.topP, 0.8);
    expect(call.sampling.maxTokens, isNull);
    expect(call.sampling.omitMaxTokens, isTrue);
    generation.cancel();
    await done;
    service.dispose();
    await transport.dispose();
  });

  test('recorded SSE yields real text and uses only the selected route', () async {
    final recorded = <http.Request>[];
    final service = ChatGenerationService(HttpChatGenerationRepository(
      clientFactory: () => MockClient((request) async {
        recorded.add(request);
        return http.Response(
          'data: {"choices":[{"delta":{"content":"real "},"finish_reason":null}]}\n\n'
          'data: {"choices":[{"delta":{"content":"answer"},"finish_reason":"stop"}]}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    ));
    final generation = _start(service, request: ChatGenerationRequest(
      customApi: const ChatCustomApiOptions(sampling: SamplingParameters(temperature: 0.5, maxTokens: 32)),
    ));
    final signals = await generation.signals.toList();
    final result = await generation.result;
    expect(recorded, hasLength(1));
    expect(recorded.single.url.toString(), 'https://selected.invalid/v1/chat/completions');
    expect(recorded.single.headers['Authorization'], 'Bearer private-key');
    final body = jsonDecode(recorded.single.body) as Map<String, dynamic>;
    expect(body['model'], 'selected-model');
    expect(body['temperature'], 0.5);
    expect(body['max_tokens'], 32);
    expect(result.kind, ChatGenerationResultKind.completed);
    expect(result.text, 'real answer');
    expect(signals.first.kind, ChatGenerationSignalKind.started);
    expect(signals[signals.length - 2].kind, ChatGenerationSignalKind.completed);
    expect(signals.last.kind, ChatGenerationSignalKind.ended);
    expect(signals.every((signal) => signal.generationId == generation.id), isTrue);
    expect(service.cancel(generation.id), isFalse);
    expect(result.toString(), isNot(contains('real answer')));
    service.dispose();
  });

  test('all finish reasons preserve real text and exclude reasoning from result', () async {
    for (final reason in ChatFinishReason.values) {
      final transport = MemoryChatGenerationRepository();
      final service = ChatGenerationService(transport);
      final generation = _start(service);
      final done = generation.signals.toList();
      await _tick();
      transport.calls.single.reasoning('private thought');
      transport.calls.single.text('partial or full reply');
      transport.calls.single.finish(reason);
      final signals = await done;
      final result = await generation.result;
      expect(result.kind, ChatGenerationResultKind.completed);
      expect(result.text, 'partial or full reply');
      expect(result.reason, reason);
      expect(signals.where((signal) => signal.kind == ChatGenerationSignalKind.completed), hasLength(1));
      expect(signals.last.kind, ChatGenerationSignalKind.ended);
      expect(result.toString(), isNot(contains('private thought')));
      service.dispose();
      await transport.dispose();
    }
  });

  test('throwing routing observer fails safely before transport starts', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final generation = service.start(
      targetTurnId: 'turn', plan: _plan(), messages: _messages,
      isCurrent: () => true,
      onAttempts: (_) => throw StateError('private observer details'),
    );
    final signals = await generation.signals.toList();
    expect(transport.calls, isEmpty);
    expect((await generation.result).failure, ChatFailureKind.request);
    expect(signals.map((signal) => signal.kind), [
      ChatGenerationSignalKind.started, ChatGenerationSignalKind.failed, ChatGenerationSignalKind.ended,
    ]);
    expect(signals.join(), isNot(contains('private observer details')));
    service.dispose();
    await transport.dispose();
  });

  test('once applies only to its accepted turn, including cancellation before listen', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    service.injections.inject('turn-a', const [
      ChatPromptInjection(id: 'one', role: ChatMessageRole.system, content: 'once', once: true),
      ChatPromptInjection(id: 'keep', role: ChatMessageRole.system, content: 'repeat'),
    ]);
    final other = _start(service, target: 'turn-b');
    other.cancel();
    await other.signals.drain<void>();
    expect(service.injections.snapshot('turn-a'), hasLength(2));

    final first = _start(service, target: 'turn-a');
    final firstDone = first.signals.toList();
    await _tick();
    expect(transport.calls.single.messages.map((message) => message.content), ['question', 'once', 'repeat']);
    expect(service.injections.snapshot('turn-a').map((value) => value.id), ['keep']);
    first.cancel();
    await firstDone;

    final retry = _start(service, target: 'turn-a');
    final retryDone = retry.signals.toList();
    await _tick();
    expect(transport.calls.last.messages.map((message) => message.content), ['question', 'repeat']);
    retry.cancel();
    await retryDone;

    service.injections.inject('turn-c', const [ChatPromptInjection(id: 'one', role: ChatMessageRole.user, content: 'one', once: true)]);
    final neverStarted = _start(service, target: 'turn-c');
    expect(service.cancel(neverStarted.id), isTrue);
    expect(service.cancel(neverStarted.id), isFalse);
    expect(service.injections.snapshot('turn-c'), isEmpty);
    expect((await neverStarted.signals.toList()).map((signal) => signal.kind), [
      ChatGenerationSignalKind.stopped, ChatGenerationSignalKind.ended,
    ]);
    expect(transport.calls, hasLength(2));
    service.dispose();
    await transport.dispose();
  });

  test('invalid request does not consume injections or start transport', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    service.injections.inject('turn', const [ChatPromptInjection(id: 'once', role: ChatMessageRole.user, content: 'one', once: true)]);
    expect(() => _start(service, request: ChatGenerationRequest(overrides: const {'unknown': 'x'})), throwsA(isA<ChatFailure>()));
    expect(service.injections.snapshot('turn'), hasLength(1));
    expect(transport.calls, isEmpty);
    service.dispose();
    await transport.dispose();
  });

  test('multiple concurrent ids cancel independently and suppress late events', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final first = _start(service, target: 'one');
    final second = _start(service, target: 'two');
    final firstDone = first.signals.toList();
    final secondDone = second.signals.toList();
    expect(first.id, matches(RegExp(r'^[0-9a-f]{48}$')));
    expect(first.id, isNot(second.id));
    expect(service.cancel('unknown'), isFalse);
    await _tick();
    transport.calls.first.text('first');
    await _tick();
    expect(service.cancel(first.id), isTrue);
    transport.calls.first.text('late');
    transport.calls.first.reasoning('late secret');
    transport.calls.first.fail(StateError('raw URL/key/response'));
    transport.calls.first.finish();
    transport.calls.last.text('second');
    transport.calls.last.finish();
    final firstSignals = await firstDone;
    final secondSignals = await secondDone;
    expect(firstSignals.map((signal) => signal.kind), [
      ChatGenerationSignalKind.started, ChatGenerationSignalKind.delta,
      ChatGenerationSignalKind.stopped, ChatGenerationSignalKind.ended,
    ]);
    expect((await first.result).text, isNull);
    expect((await first.result).kind, ChatGenerationResultKind.stopped);
    expect((await second.result).text, 'second');
    expect(secondSignals.last.kind, ChatGenerationSignalKind.ended);
    expect(transport.calls.first.cancellations, greaterThan(0));
    service.dispose();
    await transport.dispose();
  });

  test('cancel while paused discards queued content before resuming', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final generation = _start(service);
    final signals = <ChatGenerationSignal>[];
    final done = Completer<void>();
    final subscription = generation.signals.listen(signals.add, onDone: done.complete);
    await _tick();
    subscription.pause();
    transport.calls.single.text('queued');
    await _tick();
    generation.cancel();
    subscription.resume();
    await done.future;
    expect(signals.map((signal) => signal.kind), [
      ChatGenerationSignalKind.started, ChatGenerationSignalKind.stopped, ChatGenerationSignalKind.ended,
    ]);
    service.dispose();
    await transport.dispose();
  });

  test('reentrant cancellation from a delta emits one terminal and no late content', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final generation = _start(service);
    final signals = <ChatGenerationSignal>[];
    final done = Completer<void>();
    generation.signals.listen((signal) {
      signals.add(signal);
      if (signal.kind == ChatGenerationSignalKind.delta) {
        service.cancel(generation.id);
      }
    }, onDone: done.complete);
    await _tick();
    transport.calls.single.text('first');
    transport.calls.single.text('late');
    transport.calls.single.finish();
    await done.future;
    expect(signals.where((signal) => signal.kind == ChatGenerationSignalKind.delta), hasLength(1));
    expect(signals.map((signal) => signal.kind).last, ChatGenerationSignalKind.ended);
    expect((await generation.result).kind, ChatGenerationResultKind.stopped);
    service.dispose();
    await transport.dispose();
  });

  test('raw exceptions and early EOF become one sanitized failure then end', () async {
    for (final closeOnly in [false, true]) {
      final transport = MemoryChatGenerationRepository();
      final service = ChatGenerationService(transport);
      final generation = _start(service);
      final signals = generation.signals.toList();
      await _tick();
      if (closeOnly) {
        await transport.calls.single.controller.close();
      } else {
        transport.calls.single.fail(StateError('private response URL key'));
      }
      final received = await signals;
      final result = await generation.result;
      expect(result.failure, closeOnly ? ChatFailureKind.interrupted : ChatFailureKind.request);
      expect(result.text, isNull);
      expect(received.map((signal) => signal.kind), [
        ChatGenerationSignalKind.started, ChatGenerationSignalKind.failed, ChatGenerationSignalKind.ended,
      ]);
      expect(received.join(), isNot(contains('private')));
      service.dispose();
      await transport.dispose();
    }
  });

  test('byte limit is enforced before transport and once consumption', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final request = ChatGenerationRequest(orderedPrompts: [
      ChatOrderedPrompt(id: 'big', role: ChatMessageRole.user, content: List.filled(ChatGenerationPromptPlanner.maxPromptBytes + 1, 'a').join()),
    ]);
    expect(() => _start(service, request: request), throwsA(isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    )));
    expect(transport.calls, isEmpty);
    service.dispose();
    await transport.dispose();
  });

  test('response byte cap and stale owner never release a completed result', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final generation = _start(service);
    final signals = generation.signals.toList();
    await _tick();
    transport.calls.single.text(List.filled(400000, '界').join());
    await signals;
    expect((await generation.result).failure, ChatFailureKind.responseTooLarge);
    var current = true;
    final stale = _start(service, isCurrent: () => current);
    final staleSignals = stale.signals.toList();
    await _tick();
    current = false;
    transport.calls.last.text('late');
    transport.calls.last.finish();
    await staleSignals;
    expect((await stale.result).text, isNull);
    expect((await stale.result).kind, ChatGenerationResultKind.stopped);
    service.dispose();
    await transport.dispose();
  });
}
