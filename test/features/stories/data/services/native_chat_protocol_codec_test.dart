// 验证三种原生模型协议的端点、请求体和响应解析边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/data/services/native_chat_protocol_codec.dart';
import 'package:nyx/features/stories/data/services/native_chat_response_parser.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

void main() {
  const messages = [
    ChatMessage(role: ChatMessageRole.system, content: 'system'),
    ChatMessage(role: ChatMessageRole.user, content: 'hello'),
  ];
  test('Anthropic separates system, maps headers and thinking budget', () {
    const c = ModelConnection(
      baseUrl: 'https://api.anthropic.com',
      apiKey: 'secret',
      modelId: 'claude',
      protocol: ModelProtocol.anthropicMessages,
      reasoningEffort: ReasoningEffort.high,
      thinkingMode: ThinkingMode.enabled,
    );
    expect(
      NativeChatProtocolCodec.endpoint(c, stream: true).path,
      '/v1/messages',
    );
    expect(NativeChatProtocolCodec.headers(c), {
      'x-api-key': 'secret',
      'anthropic-version': '2023-06-01',
    });
    final body = jsonDecode(
      utf8.decode(
        NativeChatProtocolCodec.encode(
          connection: c,
          messages: messages,
          sampling: const SamplingParameters(),
          maxTokens: 512,
        ),
      ),
    ) as Map;
    expect(body['system'], 'system');
    expect((body['messages'] as List).single['role'], 'user');
    expect(body['thinking'], {'type': 'enabled', 'budget_tokens': 8192});
  });
  test('Gemini stream endpoint, system instruction and thought parts', () {
    const c = ModelConnection(
      baseUrl: 'https://generativelanguage.googleapis.com',
      apiKey: 'secret',
      modelId: 'gemini-2.5-flash',
      protocol: ModelProtocol.geminiGenerateContent,
      reasoningEffort: ReasoningEffort.low,
    );
    expect(
      NativeChatProtocolCodec.endpoint(c, stream: true).queryParameters['alt'],
      'sse',
    );
    expect(NativeChatProtocolCodec.headers(c)['x-goog-api-key'], 'secret');
    final body = jsonDecode(
      utf8.decode(
        NativeChatProtocolCodec.encode(
          connection: c,
          messages: messages,
          sampling: const SamplingParameters(),
          maxTokens: 42,
        ),
      ),
    ) as Map;
    expect(body['systemInstruction'], {
      'parts': [
        {'text': 'system'},
      ],
    });
    expect(body['generationConfig']['thinkingConfig']['thinkingLevel'], 'LOW');
    final parser = NativeChatResponseParser(
      ModelProtocol.geminiGenerateContent,
    );
    final events = parser
        .add(
          utf8.encode(
            'data: {"candidates":[{"content":{"parts":[{"text":"think","thought":true},{"text":"answer"}]},"finishReason":"STOP"}]}\n\n',
          ),
        )
        .toList();
    expect(events.whereType<ChatReasoningDelta>().single.text, 'think');
    expect(events.whereType<ChatTextDelta>().single.text, 'answer');
    expect(
      events.whereType<ChatCompleted>().single.reason,
      ChatFinishReason.stop,
    );
  });
  test('Anthropic content block stream separates text and thinking deltas', () {
    final parser = NativeChatResponseParser(ModelProtocol.anthropicMessages);
    final events = <ChatGenerationEvent>[];
    for (final line in [
      'data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"why"}}\n\n',
      'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"yes"}}\n\n',
      'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n',
    ]) {
      events.addAll(parser.add(utf8.encode(line)));
    }
    expect(events.whereType<ChatReasoningDelta>().single.text, 'why');
    expect(events.whereType<ChatTextDelta>().single.text, 'yes');
    expect(events.whereType<ChatCompleted>(), hasLength(1));
  });
}
