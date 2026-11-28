// 通过真实路由执行器验证跨供应商协议候选的顺序、故障切换与禁止重复计费边界。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_route_planner.dart';
import 'package:nyx/features/stories/data/services/native_chat_protocol_codec.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_route_executor.dart';

const _a = ModelReference(providerId: 'a', modelId: 'model-a');
const _b = ModelReference(providerId: 'b', modelId: 'model-b');
const _c = ModelReference(providerId: 'c', modelId: 'model-c');

ModelExecutionPlan _plan({int attempts = 3}) => ModelRoutePlanner.resolve(
  ModelConfiguration(
    providers: [
      for (final (ref, protocol) in [
        (_a, ModelProtocol.openAiChat),
        (_b, ModelProtocol.anthropicMessages),
        (_c, ModelProtocol.geminiGenerateContent),
      ]) ModelProvider(
        id: ref.providerId, name: ref.providerId,
        baseUrl: 'https://${ref.providerId}.invalid/v1', apiKey: '${ref.providerId}-secret',
        modelIds: [ref.modelId], protocol: protocol,
      ),
    ],
    groups: [ModelRoutingGroup(
      id: 'route', name: '路由', members: const [_b, _a, _c],
      strategy: ModelRoutingStrategy.ordered, maxAttempts: attempts,
    )],
    currentTarget: const RoutingModelTarget('route'),
  ),
)!;

void main() {
  for (final status in [429, 502, 503, 504]) {
    test('明确拒绝 $status 后按组顺序切换供应商并保留协议', () async {
      final repository = _Repository([
        [ChatFailure(status == 429 ? ChatFailureKind.rateLimited : ChatFailureKind.request,
          phase: ChatFailurePhase.responseRejected, statusCode: status)],
        [const ChatFailure(ChatFailureKind.request,
          phase: ChatFailurePhase.responseRejected, statusCode: 503)],
        [const ChatTextDelta('answer'), const ChatCompleted(ChatFinishReason.stop)],
      ]);
      var attempts = <ChatRouteAttempt>[];
      final generation = ChatRouteExecutor(repository).generate(
        plan: _plan(), messages: const [], isCurrent: () => true,
        onAttempts: (value) => attempts = value,
      );
      final events = await generation.events.toList();
      expect(events.whereType<ChatTextDelta>().single.text, 'answer');
      expect(repository.calls.map((call) => call.modelId), ['model-b', 'model-a', 'model-c']);
      expect(repository.calls.map((call) => call.protocol), [
        ModelProtocol.anthropicMessages, ModelProtocol.openAiChat, ModelProtocol.geminiGenerateContent,
      ]);
      expect(repository.calls.map((call) => call.apiKey), ['b-secret', 'a-secret', 'c-secret']);
      expect(attempts.map((attempt) => attempt.reference), [_b, _a, _c]);
      expect(attempts.map((attempt) => attempt.result), [
        ChatRouteResult.failed, ChatRouteResult.failed, ChatRouteResult.complete,
      ]);
      expect('$attempts', isNot(contains('secret')));
    });
  }

  test('预算耗尽终止，不请求预算外候选', () async {
    const failure = ChatFailure(ChatFailureKind.request,
      phase: ChatFailurePhase.responseRejected, statusCode: 503);
    final repository = _Repository([[failure], [failure], [const ChatTextDelta('must not send')]]);
    final generation = ChatRouteExecutor(repository).generate(
      plan: _plan(attempts: 2), messages: const [], isCurrent: () => true, onAttempts: (_) {},
    );
    await expectLater(generation.events.toList(), throwsA(same(failure)));
    expect(repository.calls.map((call) => call.modelId), ['model-b', 'model-a']);
  });

  for (final failure in [
    const ChatFailure(ChatFailureKind.authentication, phase: ChatFailurePhase.responseRejected, statusCode: 401),
    const ChatFailure(ChatFailureKind.redirect, phase: ChatFailurePhase.responseRejected, statusCode: 307),
    const ChatFailure(ChatFailureKind.timeout),
    const ChatFailure(ChatFailureKind.request, phase: ChatFailurePhase.responseAccepted, statusCode: 200),
  ]) {
    test('${failure.kind.name}/${failure.phase.name} 不跨供应商重发', () async {
      final repository = _Repository([[failure]]);
      final generation = ChatRouteExecutor(repository).generate(
        plan: _plan(), messages: const [], isCurrent: () => true, onAttempts: (_) {},
      );
      await expectLater(generation.events.toList(), throwsA(same(failure)));
      expect(repository.calls, hasLength(1));
    });
  }

  test('收到正文或推理事件后即使出现可切换错误也禁止重发', () async {
    for (final accepted in [const ChatTextDelta('prefix'), const ChatReasoningDelta('reason')]) {
      final repository = _Repository([[accepted, const ChatFailure(ChatFailureKind.request,
        phase: ChatFailurePhase.responseRejected, statusCode: 503)]]);
      final generation = ChatRouteExecutor(repository).generate(
        plan: _plan(), messages: const [], isCurrent: () => true, onAttempts: (_) {},
      );
      await expectLater(generation.events.toList(), throwsA(isA<ChatFailure>()
        .having((error) => error.phase, 'phase', ChatFailurePhase.responseAccepted)));
      expect(repository.calls, hasLength(1));
    }
  });

  test('观察到失败后取消或会话失效并取消，后续候选不会启动', () async {
    for (final cancel in [true, false]) {
      var current = true;
      final repository = _Repository([[const ChatFailure(ChatFailureKind.request,
        phase: ChatFailurePhase.responseRejected, statusCode: 503)]]);
      late ChatGeneration generation;
      generation = ChatRouteExecutor(repository).generate(
        plan: _plan(), messages: const [], isCurrent: () => current,
        onAttempts: (attempts) {
          if (attempts.last.result != ChatRouteResult.failed) return;
          if (!cancel) current = false;
          generation.cancel();
        },
      );
      expect(await generation.events.toList(), isEmpty);
      expect(repository.calls, hasLength(1));
    }
  });

  test('计划经原生编解码器保留三种协议的消息和端点', () {
    for (final candidate in _plan().candidates) {
      final connection = candidate.connection;
      final body = jsonDecode(utf8.decode(NativeChatProtocolCodec.encode(
        connection: connection,
        messages: const [ChatMessage(role: ChatMessageRole.system, content: 'system'),
          ChatMessage(role: ChatMessageRole.user, content: 'hello')],
        sampling: const SamplingParameters(), maxTokens: 128,
      ))) as Map;
      final endpoint = NativeChatProtocolCodec.endpoint(connection, stream: true);
      switch (connection.protocol) {
        case ModelProtocol.openAiChat:
          expect(endpoint.path, endsWith('/chat/completions'));
          expect(body['messages'], hasLength(2));
        case ModelProtocol.anthropicMessages:
          expect(endpoint.path, endsWith('/messages'));
          expect(body['system'], 'system');
          expect(body['messages'], hasLength(1));
        case ModelProtocol.geminiGenerateContent:
          expect(endpoint.path, contains('model-c:streamGenerateContent'));
          expect(body['systemInstruction'], isNotNull);
          expect(body['contents'], hasLength(1));
      }
      expect(jsonEncode(body), isNot(contains('secret')));
      expect(endpoint.toString(), isNot(contains('secret')));
    }
  });
}

final class _Repository implements ChatGenerationRepository {
  _Repository(this.scripts);
  final List<List<Object>> scripts;
  final calls = <ModelConnection>[];

  @override
  ChatGeneration generate({required ModelConnection connection,
    required List<ChatMessage> messages, SamplingParameters sampling = const SamplingParameters()}) {
    calls.add(connection);
    return _Generation(scripts[calls.length - 1]);
  }
}

final class _Generation implements ChatGeneration {
  _Generation(this.script);
  final List<Object> script;
  bool cancelled = false;

  @override
  Stream<ChatGenerationEvent> get events async* {
    for (final event in script) {
      if (cancelled) return;
      if (event is ChatGenerationEvent) { yield event; } else { throw event; }
    }
  }

  @override
  void cancel() => cancelled = true;
}
