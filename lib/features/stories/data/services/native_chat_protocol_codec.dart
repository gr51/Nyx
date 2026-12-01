// 编码 OpenAI、Anthropic 和 Gemini 原生聊天请求并派生各协议端点。
import 'dart:convert';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

abstract final class NativeChatProtocolCodec {
  static Uri endpoint(ModelConnection connection, {required bool stream}) {
    final base = connection.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    switch (connection.protocol) {
      case ModelProtocol.openAiChat:
        return Uri.parse('$base/chat/completions');
      case ModelProtocol.anthropicMessages:
        final apiBase = base.endsWith('/v1') ? base : '$base/v1';
        return Uri.parse('$apiBase/messages');
      case ModelProtocol.geminiGenerateContent:
        final apiBase = base.endsWith('/v1beta') || base.endsWith('/v1')
            ? base
            : '$base/v1beta';
        final action = stream
            ? 'streamGenerateContent?alt=sse'
            : 'generateContent';
        return Uri.parse(
          '$apiBase/models/${Uri.encodeComponent(connection.modelId)}:$action',
        );
    }
  }

  static Map<String, String> headers(ModelConnection c) => {
    if (c.apiKey.isNotEmpty)
      if (c.protocol == ModelProtocol.anthropicMessages)
        'x-api-key': c.apiKey
      else if (c.protocol == ModelProtocol.geminiGenerateContent)
        'x-goog-api-key': c.apiKey
      else
        'Authorization': 'Bearer ${c.apiKey}',
    if (c.protocol == ModelProtocol.anthropicMessages)
      'anthropic-version': '2023-06-01',
    for (final entry in c.headers.entries)
      if (entry.value.isNotEmpty) entry.key: entry.value,
  };

  static List<int> encode({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required SamplingParameters sampling,
    required int maxTokens,
  }) {
    final system = messages
        .where((m) => m.role == ChatMessageRole.system)
        .map((m) => m.content)
        .join('\n\n');
    final conversation = messages
        .where((m) => m.role != ChatMessageRole.system)
        .toList();
    final body = <String, Object?>{};
    switch (connection.protocol) {
      case ModelProtocol.openAiChat:
        body.addAll({
          'model': connection.modelId,
          'messages': [
            for (final m in messages)
              {'role': m.role.value, 'content': m.openAiContent},
          ],
          'stream': true,
        });
        _sampling(
          body,
          connection,
          sampling,
          maxTokens,
          maxField: 'max_tokens',
        );
        if (connection.reasoningEffort != ReasoningEffort.auto) {
          body['reasoning_effort'] = connection.reasoningEffort.name;
        }
        if (connection.thinkingMode != ThinkingMode.auto) {
          body['thinking'] = {'type': connection.thinkingMode.name};
        }
      case ModelProtocol.anthropicMessages:
        body.addAll({
          'model': connection.modelId,
          'messages': [
            for (final m in conversation)
              {
                'role': m.role == ChatMessageRole.assistant
                    ? 'assistant'
                    : 'user',
                'content': m.images.isEmpty ? m.content : [
                  if (m.content.isNotEmpty) {'type': 'text', 'text': m.content},
                  for (final image in m.images) {
                    'type': 'image',
                    'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': image.base64},
                  },
                ],
              },
          ],
          'stream': true,
        });
        if (system.isNotEmpty) body['system'] = system;
        _sampling(
          body,
          connection,
          sampling,
          maxTokens,
          maxField: 'max_tokens',
        );
        if (connection.thinkingMode != ThinkingMode.disabled &&
            (connection.thinkingMode == ThinkingMode.enabled ||
                connection.reasoningEffort != ReasoningEffort.auto)) {
          final budget = connection.reasoningEffort == ReasoningEffort.auto
              ? 4096
              : _budget(connection.reasoningEffort);
          final currentMax = body['max_tokens'];
          if (currentMax is int && currentMax <= budget) {
            body['max_tokens'] = budget + 1024;
          }
          body['thinking'] = {
            'type': 'enabled',
            'budget_tokens': budget,
          };
        }
      case ModelProtocol.geminiGenerateContent:
        body.addAll({
          'contents': [
            for (final m in conversation)
              {
                'role': m.role == ChatMessageRole.assistant ? 'model' : 'user',
                'parts': [
                  if (m.content.isNotEmpty || m.images.isEmpty) {'text': m.content},
                  for (final image in m.images)
                    {'inline_data': {'mime_type': 'image/jpeg', 'data': image.base64}},
                ],
              },
          ],
        });
        if (system.isNotEmpty) {
          body['systemInstruction'] = {
            'parts': [
              {'text': system},
            ],
          };
        }
        final generation = <String, Object?>{};
        if (sampling.temperature != null) {
          generation['temperature'] = sampling.temperature;
        }
        if (sampling.topP != null && sampling.topP! > 0) {
          generation['topP'] = sampling.topP;
        }
        if (!sampling.omitMaxTokens) {
          generation['maxOutputTokens'] = sampling.maxTokens ?? maxTokens;
        }
        if (sampling.topK != null && sampling.topK! > 0) {
          generation['topK'] = sampling.topK;
        }
        if (sampling.stop case final stop? when stop.isNotEmpty) {
          generation['stopSequences'] = stop;
        }
        if (sampling.seed != null) generation['seed'] = sampling.seed;
        final thinking = connection.thinkingMode == ThinkingMode.disabled
            ? 'MINIMAL'
            : switch (connection.reasoningEffort) {
                ReasoningEffort.auto => null,
                ReasoningEffort.low => 'LOW',
                ReasoningEffort.medium => 'MEDIUM',
                ReasoningEffort.high || ReasoningEffort.max => 'HIGH',
              };
        if (thinking != null ||
            connection.thinkingMode == ThinkingMode.disabled) {
          generation['thinkingConfig'] = {
            'thinkingLevel': thinking ?? 'HIGH',
            'includeThoughts': connection.thinkingMode != ThinkingMode.disabled,
          };
        }
        if (generation.isNotEmpty) body['generationConfig'] = generation;
    }
    body.addAll(connection.extraBody);
    return utf8.encode(jsonEncode(body));
  }

  static void _sampling(
    Map<String, Object?> body,
    ModelConnection c,
    SamplingParameters s,
    int max, {
    required String maxField,
  }) {
    if (!s.omitMaxTokens && !c.extraBody.containsKey(maxField)) {
      body[maxField] = s.maxTokens ?? max;
    }
    if (s.temperature != null) body['temperature'] = s.temperature;
    // 0 表示关闭核采样，但多数兼容接口要求 (0, 1]，因此留空交给服务端默认。
    if (s.topP != null && s.topP! > 0) body['top_p'] = s.topP;
    if (s.frequencyPenalty != null) {
      body['frequency_penalty'] = s.frequencyPenalty;
    }
    if (s.presencePenalty != null) body['presence_penalty'] = s.presencePenalty;
    if (s.topK != null && s.topK! > 0) body['top_k'] = s.topK;
    final stop = s.stop;
    // 各协议只发送自己支持的扩展采样字段。
    switch (c.protocol) {
      case ModelProtocol.openAiChat:
        if (s.minP != null) body['min_p'] = s.minP;
        if (s.repetitionPenalty != null && s.repetitionPenalty! > 0) {
          body['repetition_penalty'] = s.repetitionPenalty;
        }
        if (stop != null && stop.isNotEmpty) body['stop'] = stop;
        if (s.seed != null) body['seed'] = s.seed;
      case ModelProtocol.anthropicMessages:
        if (stop != null && stop.isNotEmpty) body['stop_sequences'] = stop;
      case ModelProtocol.geminiGenerateContent:
        break;
    }
  }

  static int _budget(ReasoningEffort effort) => switch (effort) {
    ReasoningEffort.low => 1024,
    ReasoningEffort.medium => 4096,
    ReasoningEffort.high => 8192,
    ReasoningEffort.max => 16384,
    ReasoningEffort.auto => 0,
  };
}
