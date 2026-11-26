// 验证推理仅通知界面，正文独立改写与完成，并屏蔽失效生成的迟到事件。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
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
  session.turns.add(ChatTurn(id: 'turn', userText: 'question', routing: ChatTurnRouting.fromPlan(plan)));
  return ChatGenerationAttempt(session: session, text: 'question', retryId: null)
    ..turnId = 'turn'
    ..messages = const [ChatMessage(role: ChatMessageRole.user, content: 'question')]
    ..plan = plan;
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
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
