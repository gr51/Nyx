// 验证真实HTTP备用安全边界、整链取消、统一期限及候选上下文冻结。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_route_executor.dart';

import '../../../../support/memory_chat_generation_repository.dart';

const _messages = [
  ChatMessage(role: ChatMessageRole.user, content: 'frozen question'),
];
const _answer =
    'data: {"choices":[{"delta":{"content":"answer"},"finish_reason":"stop"}]}\n\n';
const _candidates = [
  ModelExecutionCandidate(
    reference: ModelReference(providerId: 'provider-a', modelId: 'model-a'),
    connection: ModelConnection(
      baseUrl: 'https://a.invalid/v1',
      apiKey: 'synthetic-key-a',
      modelId: 'model-a',
    ),
  ),
  ModelExecutionCandidate(
    reference: ModelReference(
      providerId: 'provider-b',
      modelId: 'group/remote',
    ),
    connection: ModelConnection(
      baseUrl: 'https://b.invalid/v1',
      apiKey: 'synthetic-key-b',
      modelId: 'group/remote',
    ),
  ),
];

ModelExecutionPlan _plan({
  Duration timeout = const Duration(minutes: 30),
  ModelRoutingStrategy strategy = ModelRoutingStrategy.ordered,
  List<ModelExecutionCandidate> candidates = _candidates,
}) => ModelExecutionPlan(
  target: const RoutingModelTarget('route-a'),
  strategy: strategy,
  candidates: candidates,
  groupVersion: 1,
  timeout: timeout,
);

ChatGeneration _generate(
  ChatGenerationRepository repository, {
  ModelExecutionPlan? plan,
  List<ChatMessage> messages = _messages,
  void Function(List<ChatRouteAttempt>)? onAttempts,
  bool Function()? isCurrent,
}) => ChatRouteExecutor(repository).generate(
  plan: plan ?? _plan(),
  messages: messages,
  isCurrent: isCurrent ?? () => true,
  onAttempts: onAttempts ?? (_) {},
);

Future<({List<ChatGenerationEvent> events, List<Object> errors})> _collect(
  ChatGeneration value,
) async {
  final events = <ChatGenerationEvent>[];
  final errors = <Object>[];
  final done = Completer<void>();
  value.events.listen(events.add, onError: errors.add, onDone: done.complete);
  await done.future;
  return (events: events, errors: errors);
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('execution plan defaults to a thirty minute fallback', () {
    final plan = ModelExecutionPlan(
      target: DirectModelTarget(_candidates.first.reference),
      strategy: ModelRoutingStrategy.manual,
      candidates: [_candidates.first],
    );

    expect(plan.timeout, const Duration(minutes: 30));
  });

  for (final status in [429, 502, 503, 504]) {
    test(
      'actual HTTP $status -> 200 uses same context and sanitized metadata',
      () async {
        final bodies = <Map<String, dynamic>>[];
        var attempts = <ChatRouteAttempt>[];
        final repository = HttpChatGenerationRepository(
          clientFactory: () => MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return bodies.length == 1
                ? http.Response('private synthetic upstream error', status)
                : http.Response(
                    _answer,
                    200,
                    headers: {'content-type': 'text/event-stream'},
                  );
          }),
        );
        final result = await _collect(
          _generate(repository, onAttempts: (value) => attempts = value),
        );
        expect(result.errors, isEmpty);
        expect(result.events.whereType<ChatTextDelta>().single.text, 'answer');
        expect(bodies.map((v) => v['model']), ['model-a', 'group/remote']);
        expect(bodies[0]['messages'], bodies[1]['messages']);
        expect(attempts.map((a) => a.result), [
          ChatRouteResult.failed,
          ChatRouteResult.complete,
        ]);
        expect(attempts.first.failure!.statusCode, status);
        expect(
          attempts.first.failure!.phase,
          ChatFailurePhase.responseRejected,
        );
      },
    );
  }

  for (final status in [
    204,
    301,
    302,
    307,
    308,
    400,
    401,
    403,
    404,
    408,
    500,
    501,
  ]) {
    test('HTTP $status never falls back', () async {
      var calls = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          return http.Response('', status);
        }),
      );
      final result = await _collect(_generate(repository));
      expect(calls, 1);
      expect(result.errors.single, isA<ChatFailure>());
    });
  }

  final successfulBodies = <String, String>{
    'reasoning EOF': 'data: {"choices":[{"delta":{"reasoning_content":"private"}}]}\n\n',
    'inline reasoning only': 'data: {"choices":[{"delta":{"content":"<think>private</think>"},"finish_reason":"stop"}]}\n\n',
    'empty EOF': '',
    'role then EOF': 'data: {"choices":[{"delta":{"role":"assistant"}}]}\n\n',
    'invalid JSON': 'data: not-json\n\n',
    'upstream error': 'event: error\ndata: {"status":503}\n\n',
    'error payload': 'data: {"error":{"status":429}}\n\n',
    'tool': 'data: {"choices":[{"delta":{"tool_calls":[]}}]}\n\n',
    'refusal': 'data: {"choices":[{"delta":{"refusal":"no"},"finish_reason":"stop"}]}\n\n',
    'partial EOF': 'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n',
    'length': 'data: {"choices":[{"delta":{"content":"cut"},"finish_reason":"length"}]}\n\n',
    'filter': 'data: {"choices":[{"delta":{"content":"cut"},"finish_reason":"content_filter"}]}\n\n',
    'empty finish': 'data: [DONE]\n\n',
  };
  for (final entry in successfulBodies.entries) {
    test('accepted HTTP200 ${entry.key} never changes model', () async {
      var calls = 0;
      var attempts = <ChatRouteAttempt>[];
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          return http.Response(
            entry.value,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      await _collect(
        _generate(repository, onAttempts: (value) => attempts = value),
      );
      expect(calls, 1);
      expect(attempts.single.result, isNot(ChatRouteResult.pending));
      if (attempts.single.failure != null) {
        expect(
          attempts.single.failure!.phase,
          ChatFailurePhase.responseAccepted,
        );
        expect(attempts.single.failure!.permitsOrderedFallback, isFalse);
      }
    });
  }

  test(
    'HTTP200 before any text still prevents fallback on body error',
    () async {
      var calls = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient.streaming((_, _) async {
          calls++;
          return http.StreamedResponse(
            Stream<List<int>>.error(StateError('synthetic private')),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final result = await _collect(_generate(repository));
      final failure = result.errors.single as ChatFailure;
      expect(failure.phase, ChatFailurePhase.responseAccepted);
      expect(failure.kind, ChatFailureKind.interrupted);
      expect(calls, 1);
    },
  );

  test(
    'network error and header/accepted idle timeout never fall back',
    () async {
      var calls = 0;
      final broken = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          throw StateError('synthetic private network diagnostic');
        }),
      );
      final network = await _collect(_generate(broken));
      expect(
        (network.errors.single as ChatFailure).permitsOrderedFallback,
        isFalse,
      );
      expect(calls, 1);
      for (final accepted in [false, true]) {
        calls = 0;
        final response = Completer<http.StreamedResponse>();
        final body = StreamController<List<int>>();
        final transport = HttpChatGenerationRepository(
          headerTimeout: const Duration(milliseconds: 15),
          startTimeout: const Duration(milliseconds: 15),
          idleTimeout: const Duration(milliseconds: 15),
          clientFactory: () => MockClient.streaming((_, _) async {
            calls++;
            return accepted
                ? http.StreamedResponse(body.stream, 200)
                : response.future;
          }),
        );
        final result = await _collect(_generate(transport));
        final failure = result.errors.single as ChatFailure;
        expect(failure.kind, ChatFailureKind.timeout);
        expect(
          failure.phase,
          accepted
              ? ChatFailurePhase.responseAccepted
              : ChatFailurePhase.beforeResponse,
        );
        expect(calls, 1);
        if (!accepted) {
          response.complete(http.StreamedResponse(const Stream.empty(), 503));
        }
        unawaited(body.close());
      }
    },
  );

  test(
    'stop in failed-candidate notification prevents the next HTTP request',
    () async {
      var calls = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          return http.Response('', 503);
        }),
      );
      late ChatGeneration operation;
      operation = _generate(
        repository,
        onAttempts: (value) {
          if (value.last.result == ChatRouteResult.failed) operation.cancel();
        },
      );
      final result = await _collect(operation);
      await _tick();
      expect(calls, 1);
      expect(result.errors, isEmpty);
    },
  );

  test(
    'deadline is one budget across attempts, not a new budget per candidate',
    () async {
      var calls = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return http.Response('', 503);
        }),
      );
      final clock = Stopwatch()..start();
      final result = await _collect(
        _generate(
          repository,
          plan: _plan(timeout: const Duration(milliseconds: 250)),
        ),
      );
      expect(
        (result.errors.single as ChatFailure).kind,
        ChatFailureKind.timeout,
      );
      expect(calls, 2);
      expect(clock.elapsedMilliseconds, lessThan(390));
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(calls, 2);
    },
  );

  test(
    'single-candidate strategies do not retry and ordered cap is respected',
    () async {
      for (final strategy in ModelRoutingStrategy.values) {
        var calls = 0;
        final repository = HttpChatGenerationRepository(
          clientFactory: () => MockClient((_) async {
            calls++;
            return http.Response('', 503);
          }),
        );
        final plan = _plan(
          strategy: strategy,
          candidates: strategy == ModelRoutingStrategy.ordered
              ? _candidates
              : [_candidates.first],
        );
        final result = await _collect(_generate(repository, plan: plan));
        expect(result.errors, hasLength(1));
        expect(calls, strategy == ModelRoutingStrategy.ordered ? 2 : 1);
      }
    },
  );

  test('direct target has exactly one request and repeated references never execute twice', () async {
    for (final plan in [
      ModelExecutionPlan(
        target: DirectModelTarget(_candidates.first.reference),
        strategy: ModelRoutingStrategy.manual,
        candidates: [_candidates.first],
      ),
      _plan(candidates: [_candidates.first, _candidates.first]),
    ]) {
      var calls = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => MockClient((_) async {
          calls++;
          return http.Response('', 503);
        }),
      );
      await _collect(_generate(repository, plan: plan));
      expect(calls, 1);
    }
  });

  test('failed transport is cancelled first, late errors ignored, same frozen list reused', () async {
    final transport = MemoryChatGenerationRepository();
    final messages = [..._messages];
    var attempts = <ChatRouteAttempt>[];
    final done = _collect(
      _generate(
        transport,
        messages: messages,
        onAttempts: (value) => attempts = value,
      ),
    );
    messages.clear();
    await _tick();
    final first = transport.calls.single;
    first.fail(
      const ChatFailure(
        ChatFailureKind.request,
        phase: ChatFailurePhase.responseRejected,
        statusCode: 503,
      ),
    );
    await _tick();
    await _tick();
    expect(first.cancellations, greaterThan(0));
    expect(transport.calls, hasLength(2));
    first.text('late must not leak');
    transport.calls.last.text('safe');
    transport.calls.last.finish();
    final result = await done;
    expect(result.events.whereType<ChatTextDelta>().map((e) => e.text), [
      'safe',
    ]);
    expect(transport.calls.last.messages.single.content, 'frozen question');
    expect(attempts, hasLength(2));
    await transport.dispose();
  });

  test(
    'paused timeout followed by stop emits no late content or failure',
    () async {
      final transport = MemoryChatGenerationRepository();
      final operation = _generate(
        transport,
        plan: _plan(timeout: const Duration(milliseconds: 15)),
      );
      final errors = <Object>[];
      final events = <ChatGenerationEvent>[];
      final closed = Completer<void>();
      final subscription = operation.events.listen(
        events.add,
        onError: errors.add,
        onDone: closed.complete,
      );
      subscription.pause();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      operation.cancel();
      subscription.resume();
      await closed.future;
      expect(events, isEmpty);
      expect(errors, isEmpty);
      expect(transport.calls, hasLength(1));
      await transport.dispose();
    },
  );

  test(
    'lost attempt identity between candidates cannot start another request',
    () async {
      final transport = MemoryChatGenerationRepository();
      var current = true;
      final operation = _generate(
        transport,
        isCurrent: () => current,
        onAttempts: (attempts) {
          if (attempts.last.result == ChatRouteResult.failed) current = false;
        },
      );
      final done = _collect(operation);
      await _tick();
      transport.calls.single.fail(
        const ChatFailure(
          ChatFailureKind.request,
          phase: ChatFailurePhase.responseRejected,
          statusCode: 503,
        ),
      );
      await _tick();
      await _tick();
      expect(transport.calls, hasLength(1));
      operation.cancel();
      await done;
      await transport.dispose();
    },
  );

  test('text before misleading retryable failure prohibits fallback and keeps partial output', () async {
    final transport = MemoryChatGenerationRepository();
    final done = _collect(_generate(transport));
    await _tick();
    transport.calls.single.text('partial');
    transport.calls.single.fail(
      const ChatFailure(
        ChatFailureKind.request,
        phase: ChatFailurePhase.responseRejected,
        statusCode: 503,
      ),
    );
    final result = await done;
    expect(transport.calls, hasLength(1));
    expect(result.events.whereType<ChatTextDelta>().single.text, 'partial');
    expect(
      (result.errors.single as ChatFailure).phase,
      ChatFailurePhase.responseAccepted,
    );
    await transport.dispose();
  });

  test('reasoning prohibits fallback even when the failure claims rejection', () async {
    final transport = MemoryChatGenerationRepository();
    var attempts = <ChatRouteAttempt>[];
    final done = _collect(_generate(transport, onAttempts: (value) => attempts = value));
    await _tick();
    transport.calls.single.reasoning('private');
    transport.calls.single.fail(const ChatFailure(
      ChatFailureKind.request,
      phase: ChatFailurePhase.responseRejected,
      statusCode: 503,
    ));
    final result = await done;
    expect(transport.calls, hasLength(1));
    expect(result.events.whereType<ChatReasoningDelta>().single.text, 'private');
    expect(result.events.whereType<ChatTextDelta>(), isEmpty);
    expect((result.errors.single as ChatFailure).phase, ChatFailurePhase.responseAccepted);
    expect(attempts.single.result, ChatRouteResult.failed);
    expect(attempts.single.failure!.permitsOrderedFallback, isFalse);
    await transport.dispose();
  });

  test('reasoning does not count as reply when recording route completion', () async {
    final transport = MemoryChatGenerationRepository();
    var attempts = <ChatRouteAttempt>[];
    final done = _collect(_generate(transport, onAttempts: (value) => attempts = value));
    await _tick();
    transport.calls.single.reasoning('private');
    transport.calls.single.finish();
    final result = await done;
    expect(result.errors, isEmpty);
    expect(attempts.single.result, ChatRouteResult.failed);
    expect(attempts.single.failure!.kind, ChatFailureKind.emptyResponse);
    expect(transport.calls, hasLength(1));
    await transport.dispose();
  });
}
