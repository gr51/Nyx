// 验证可信原生历史的传输边界、临时推理与正文完成，并屏蔽失效生成的迟到事件。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_service.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_generation_attempt.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_generation_runner.dart';

import '../../../../support/memory_chat_generation_repository.dart';

ChatGenerationAttempt _attempt() {
  const reference = ModelReference(providerId: 'p', modelId: 'm');
  final plan = ModelExecutionPlan(
    target: const DirectModelTarget(reference),
    strategy: ModelRoutingStrategy.manual,
    candidates: const [ModelExecutionCandidate(
      reference: reference,
      connection: ModelConnection(baseUrl: 'https://example.invalid/v1', apiKey: '', modelId: 'm'),
    )],
  );
  final session = ChatSession(
    const CharacterCard(
      id: 'a',
      name: 'A',
      description: '',
      tags: [],
      openingMessage: '',
    ),
    id: 'session', now: DateTime.utc(2026),
  );
  session.appendTurn(ChatTurn(id: 'turn', userText: 'question', routing: ChatTurnRouting.fromPlan(plan)));
  return ChatGenerationAttempt(session: session, text: 'question', retryId: null)
    ..turnId = 'turn'
    ..messages = const [ChatMessage(role: ChatMessageRole.user, content: 'question')]
    ..plan = plan;
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  for (final scenario in ['257 messages', 'aggregate above 512 KiB', 'single above 256 KiB']) {
    test('native runner without request options preserves $scenario', () async {
      final messages = switch (scenario) {
        '257 messages' => [
          for (var i = 0; i < 257; i++)
            ChatMessage(
              role: i.isEven ? ChatMessageRole.user : ChatMessageRole.assistant,
              content: 'short $i',
            ),
        ],
        'aggregate above 512 KiB' => [
          for (var i = 0; i < 3; i++)
            ChatMessage(role: ChatMessageRole.user, content: 'a' * (180 * 1024)),
        ],
        _ => [ChatMessage(role: ChatMessageRole.user, content: 'a' * (600 * 1024))],
      };
      final requests = <http.Request>[];
      final transport = HttpChatGenerationRepository(
        clientFactory: () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            'data: {"choices":[{"delta":{"content":"answer"},"finish_reason":"stop"}]}\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final attempt = _attempt()..messages = messages;
      final failures = <ChatFailureKind>[];
      var completed = 0;
      expect(attempt.generationRequest, isNull);
      await ChatGenerationRunner(transport).run(
        attempt: attempt, isCurrent: () => true,
        onDelta: () {}, onReasoningDelta: () {}, onComplete: () => completed++,
        onFailure: (kind, _) => failures.add(kind),
      );
      expect(failures, isEmpty);
      expect(completed, 1);
      expect(attempt.turn!.status, ChatTurnStatus.complete);
      expect(attempt.turn!.assistantText, 'answer');
      expect(attempt.generationId, isNotNull);
      expect(requests, hasLength(1));
      expect(requests.single.bodyBytes.length, lessThan(HttpChatGenerationRepository.hardMaxRequestBytes));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['messages'], [
        for (final message in messages)
          {'role': message.role.name, 'content': message.content},
      ]);
    });
  }

  test('native content below host cap still fails when escaped JSON exceeds transport cap', () async {
    // Backslashes double in JSON: content passes the host budget, while the
    // actual body must still fail at the unchanged transport encoder.
    final text = '\\' * (180 * 1024);
    final messages = [for (var i = 0; i < 3; i++)
      ChatMessage(role: ChatMessageRole.user, content: text),
    ];
    expect(utf8.encode(text).length * messages.length,
        lessThan(ChatGenerationPromptPlanner.maxAssembledBytes));
    var clientCreations = 0;
    final transport = HttpChatGenerationRepository(clientFactory: () {
      clientCreations++;
      return MockClient((_) async => throw StateError('Oversized body reached HTTP'));
    });
    final attempt = _attempt()..messages = messages;
    final failures = <(ChatFailureKind, ChatTurnStatus)>[];
    var completed = 0;
    await ChatGenerationRunner(transport).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () {}, onReasoningDelta: () {}, onComplete: () => completed++,
      onFailure: (kind, status) => failures.add((kind, status)),
    );
    // Assigned only after synchronous service/planner validation succeeds.
    expect(attempt.generationId, isNotNull);
    expect(failures, [(ChatFailureKind.requestTooLarge, ChatTurnStatus.failed)]);
    expect(completed, 0);
    expect(clientCreations, 0);
  });

  test('runner exposes generated id and adapts bounded prompt options', () async {
    final transport = MemoryChatGenerationRepository();
    final generations = ChatGenerationService(transport);
    final attempt = _attempt()
      ..generationRequest = ChatGenerationRequest(
        orderedPrompts: const [
          ChatOrderedPrompt(id: 'main', role: ChatMessageRole.system, content: 'old'),
          ChatOrderedPrompt.history(),
        ],
        overrides: const {'main': 'new'},
      );
    generations.injections.inject('turn', const [
      ChatPromptInjection(id: 'once', role: ChatMessageRole.user, content: 'only this turn', once: true),
    ]);
    final failures = <ChatFailureKind>[];
    final done = ChatGenerationRunner(transport, generations: generations).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () {}, onReasoningDelta: () {}, onComplete: () {},
      onFailure: (kind, _) => failures.add(kind),
    );
    await _tick();
    expect(attempt.generationId, matches(RegExp(r'^[0-9a-f]{48}$')));
    expect(transport.calls.single.messages.map((message) => message.content), ['new', 'question', 'only this turn']);
    expect(generations.injections.snapshot('turn'), isEmpty);
    transport.calls.single.text('answer');
    transport.calls.single.finish();
    await done;
    expect(attempt.turn!.assistantText, 'answer');
    expect(failures, isEmpty);
    generations.dispose();
    await transport.dispose();
  });

  test('cancel by id adapts to stopped status and suppresses late replies', () async {
    final transport = MemoryChatGenerationRepository();
    final generations = ChatGenerationService(transport);
    final attempt = _attempt();
    final failures = <(ChatFailureKind, ChatTurnStatus)>[];
    final done = ChatGenerationRunner(transport, generations: generations).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () {}, onReasoningDelta: () {}, onComplete: () {},
      onFailure: (kind, status) => failures.add((kind, status)),
    );
    await _tick();
    expect(generations.cancel(attempt.generationId!), isTrue);
    transport.calls.single.text('late');
    transport.calls.single.finish();
    await done;
    expect(failures, [(ChatFailureKind.interrupted, ChatTurnStatus.stopped)]);
    expect(attempt.turn!.assistantText, isEmpty);
    generations.dispose();
    await transport.dispose();
  });

  test('reasoning only notifies; completion rewrites only reply', () async {
    final transport = MemoryChatGenerationRepository();
    final attempt = _attempt();
    var deltas = 0;
    var reasoningNotifications = 0;
    var completed = 0;
    final failures = <ChatFailureKind>[];
    final rewritten = <String>[];
    final done = ChatGenerationRunner(transport).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () => deltas++,
      onReasoningDelta: () => reasoningNotifications++,
      onComplete: () => completed++,
      onFailure: (kind, _) => failures.add(kind),
      rewriteReply: (text) async {
        rewritten.add(text);
        return 'rewritten $text';
      },
    );
    await _tick();
    final before = deltas;
    final turn = attempt.turn;
    transport.calls.single.reasoning('private');
    transport.calls.single.reasoning(' thought');
    transport.calls.single.reasoning('');
    await _tick();
    expect(reasoningNotifications, 2);
    expect(deltas, before);
    expect(identical(attempt.turn, turn), isTrue);
    expect(attempt.reasoning, 'private thought');
    transport.calls.single.text('answer');
    transport.calls.single.finish();
    await done;
    expect(rewritten, ['answer']);
    expect(attempt.turn!.assistantText, 'rewritten answer');
    expect(attempt.turn!.status, ChatTurnStatus.complete);
    expect(completed, 1);
    expect(failures, isEmpty);
    await transport.dispose();
  });

  test('reasoning cap does not interrupt reply or length completion', () async {
    final transport = MemoryChatGenerationRepository();
    final attempt = _attempt();
    var notifications = 0;
    final failures = <(ChatFailureKind, ChatTurnStatus)>[];
    final done = ChatGenerationRunner(transport).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () {}, onReasoningDelta: () => notifications++, onComplete: () {},
      onFailure: (kind, status) => failures.add((kind, status)),
    );
    await _tick();
    transport.calls.single.reasoning(List.filled(ChatGenerationAttempt.maxReasoningCodeUnits + 1, 'x').join());
    transport.calls.single.reasoning('discard');
    transport.calls.single.text('partial');
    transport.calls.single.finish(ChatFinishReason.length);
    await done;
    expect(notifications, 1);
    expect(attempt.reasoning.length, ChatGenerationAttempt.maxReasoningCodeUnits);
    expect(attempt.turn!.assistantText, 'partial');
    expect(failures, [(ChatFailureKind.length, ChatTurnStatus.truncated)]);
    await transport.dispose();
  });

  test('reasoning alone is empty and never reaches reply rewrite', () async {
    final transport = MemoryChatGenerationRepository();
    final attempt = _attempt();
    final failures = <ChatFailureKind>[];
    var rewrites = 0;
    final done = ChatGenerationRunner(transport).run(
      attempt: attempt, isCurrent: () => true,
      onDelta: () {}, onReasoningDelta: () {}, onComplete: () {},
      onFailure: (kind, _) => failures.add(kind),
      rewriteReply: (text) async { rewrites++; return text; },
    );
    await _tick();
    transport.calls.single.reasoning('private');
    transport.calls.single.finish();
    await done;
    expect(failures, [ChatFailureKind.emptyResponse]);
    expect(attempt.turn!.assistantText, isEmpty);
    expect(rewrites, 0);
    await transport.dispose();
  });

  test('loss of current identity suppresses late reasoning and text', () async {
    final transport = MemoryChatGenerationRepository();
    final attempt = _attempt();
    var current = true;
    var notifications = 0;
    final done = ChatGenerationRunner(transport).run(
      attempt: attempt, isCurrent: () => current,
      onDelta: () {}, onReasoningDelta: () => notifications++, onComplete: () {},
      onFailure: (_, _) {},
    );
    await _tick();
    transport.calls.single.reasoning('first');
    await _tick();
    current = false;
    transport.calls.single.reasoning('late');
    transport.calls.single.text('late reply');
    await transport.calls.single.controller.close();
    attempt.operation!.cancel();
    await done;
    expect(attempt.reasoning, 'first');
    expect(attempt.turn!.assistantText, isEmpty);
    expect(notifications, 1);
    await transport.dispose();
  });
}
