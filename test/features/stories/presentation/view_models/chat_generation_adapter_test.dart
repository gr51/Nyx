// 覆盖生成生命周期到既有 runner 事件的投影、失败分类及订阅前取消。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_service.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_generation_adapter.dart';

import '../../../../support/memory_chat_generation_repository.dart';

ChatGenerationAdapter _adapter(ChatGenerationService service) {
  const reference = ModelReference(providerId: 'p', modelId: 'm');
  return ChatGenerationAdapter(service.start(
    targetTurnId: 'turn',
    plan: ModelExecutionPlan(
      target: const DirectModelTarget(reference),
      strategy: ModelRoutingStrategy.manual,
      candidates: const [ModelExecutionCandidate(
        reference: reference,
        connection: ModelConnection(baseUrl: 'https://example.invalid/v1', apiKey: '', modelId: 'm'),
      )],
    ),
    messages: const [ChatMessage(role: ChatMessageRole.user, content: 'question')],
    isCurrent: () => true,
    onAttempts: (_) {},
  ));
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('only reasoning, text and completion reach the existing event stream', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final operation = _adapter(service);
    final done = operation.events.toList();
    await _tick();
    transport.calls.single.reasoning('thought');
    transport.calls.single.text('reply');
    transport.calls.single.finish();
    final events = await done;
    expect(events, hasLength(3));
    expect(events[0], isA<ChatReasoningDelta>());
    expect(events[1], isA<ChatTextDelta>());
    expect(events[2], isA<ChatCompleted>());
    service.dispose();
    await transport.dispose();
  });

  test('a failure becomes one sanitized ChatFailure and stream done', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final operation = _adapter(service);
    final errors = <Object>[];
    final done = Completer<void>();
    operation.events.listen((_) {}, onError: errors.add, onDone: done.complete);
    await _tick();
    transport.calls.single.fail(StateError('secret'));
    await done.future;
    expect(errors.single, isA<ChatFailure>().having((failure) => failure.kind, 'kind', ChatFailureKind.request));
    expect(errors.single.toString(), isNot(contains('secret')));
    service.dispose();
    await transport.dispose();
  });

  test('cancel before listen closes silently without a transport call', () async {
    final transport = MemoryChatGenerationRepository();
    final service = ChatGenerationService(transport);
    final operation = _adapter(service);
    operation.cancel();
    operation.cancel();
    expect(await operation.events.toList(), isEmpty);
    expect(transport.calls, isEmpty);
    service.dispose();
    await transport.dispose();
  });
}
