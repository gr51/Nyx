// 编码 OpenAI、Anthropic 和 Gemini 原生聊天请求并派生各协议端点。
import 'dart:convert';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/plugins/domain/models/nyx_generation_options.dart';

abstract final class NativeChatProtocolCodec {
  static Uri endpoint(ModelConnection connection, {bool? stream}) {
    final useStream = stream ?? connection.streaming;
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
        final action = useStream
            ? 'streamGenerateContent?alt=sse'
            : 'generateContent';
        return Uri.parse(
          '$apiBase/models/${Uri.encodeComponent(connection.modelId)}:$action',
        );
    }
  }

  static Map<String, String> headers(ModelConnection c) {
    final customKeys = {
      for (final entry in c.headers.entries)
        if (entry.value.isNotEmpty) entry.key.toLowerCase(),
    };
    return {
      for (final entry in c.defaultUserAgent.defaultHeaders.entries)
        if (!customKeys.contains(entry.key.toLowerCase()))
          entry.key: entry.value,
      if (c.apiKey.isNotEmpty)
        if (c.protocol == ModelProtocol.anthropicMessages)
          'x-api-key': c.apiKey
        else if (c.protocol == ModelProtocol.geminiGenerateContent)
          'x-goog-api-key': c.apiKey
        else
          'Authorization': 'Bearer ${c.apiKey}',
      if (c.protocol == ModelProtocol.anthropicMessages &&
          !customKeys.contains('anthropic-version'))
        'anthropic-version': '2023-06-01',
      for (final entry in c.headers.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };
  }

  /// 为 OpenAI 兼容协议生成思考模式与推理强度请求字段；已由 [ModelConnection.extraBody] 指定的键不再重复写入。
  static Map<String, Object?> openAiThinkingFields(ModelConnection connection) {
    final fields = <String, Object?>{};
    final extra = connection.extraBody;
    if (connection.reasoningEffort != ReasoningEffort.auto &&
        !extra.containsKey('reasoning_effort')) {
      fields['reasoning_effort'] = connection.reasoningEffort.name;
    }
    if (connection.thinkingMode != ThinkingMode.auto) {
      final host = Uri.tryParse(connection.baseUrl)?.host.toLowerCase() ?? '';
      final model = connection.modelId.toLowerCase();
      if (host.contains('dashscope') || model.contains('qwen')) {
        if (!extra.containsKey('enable_thinking')) {
          fields['enable_thinking'] =
              connection.thinkingMode == ThinkingMode.enabled;
        }
      } else if (host == 'api.openai.com') {
        if (connection.thinkingMode == ThinkingMode.disabled &&
            !fields.containsKey('reasoning_effort') &&
            !extra.containsKey('reasoning_effort')) {
          fields['reasoning_effort'] = 'none';
        }
      } else if (!extra.containsKey('thinking')) {
        fields['thinking'] = {'type': connection.thinkingMode.name};
      }
    }
    return fields;
  }

  static bool _isGemini25Model(String modelId) =>
      modelId.toLowerCase().contains('gemini-2.5');

  static List<int> encode({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required SamplingParameters sampling,
    required int maxTokens,
    NyxGenerationOptions? options,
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
          'messages': [for (final m in messages) m.openAiMessage],
          'stream': connection.streaming,
        });
        _sampling(
          body,
          connection,
          sampling,
          maxTokens,
          maxField: 'max_tokens',
        );
        body.addAll(openAiThinkingFields(connection));
      case ModelProtocol.anthropicMessages:
        body.addAll({
          'model': connection.modelId,
          'messages': _nativeMessages(conversation, gemini: false),
          'stream': connection.streaming,
        });
        if (system.isNotEmpty) body['system'] = system;
        _sampling(
          body,
          connection,
          sampling,
          maxTokens,
          maxField: 'max_tokens',
        );
        if (connection.thinkingMode == ThinkingMode.disabled) {
          body['thinking'] = const {'type': 'disabled'};
        } else if (connection.thinkingMode == ThinkingMode.enabled ||
            connection.reasoningEffort != ReasoningEffort.auto) {
          final budget = connection.reasoningEffort == ReasoningEffort.auto
              ? 4096
              : _budget(connection.reasoningEffort);
          final currentMax = body['max_tokens'];
          if (currentMax is int && currentMax <= budget) {
            body['max_tokens'] = budget + 1024;
          }
          body['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
        }
      case ModelProtocol.geminiGenerateContent:
        body.addAll({'contents': _nativeMessages(conversation, gemini: true)});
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
        if (_isGemini25Model(connection.modelId)) {
          // Gemini 2.5 系列使用 thinkingBudget（0 关闭，-1 动态思考），不支持 thinkingLevel。
          if (connection.thinkingMode == ThinkingMode.disabled) {
            generation['thinkingConfig'] = const {
              'thinkingBudget': 0,
              'includeThoughts': false,
            };
          } else if (connection.thinkingMode == ThinkingMode.enabled ||
              connection.reasoningEffort != ReasoningEffort.auto) {
            final budget = connection.reasoningEffort == ReasoningEffort.auto
                ? -1
                : _budget(connection.reasoningEffort);
            generation['thinkingConfig'] = {
              'thinkingBudget': budget,
              'includeThoughts': true,
            };
          }
        } else {
          // Gemini 3+ 使用 thinkingLevel；不能与 thinkingBudget 混用。
          final level = connection.thinkingMode == ThinkingMode.disabled
              ? 'MINIMAL'
              : switch (connection.reasoningEffort) {
                  ReasoningEffort.auto => null,
                  ReasoningEffort.low => 'LOW',
                  ReasoningEffort.medium => 'MEDIUM',
                  ReasoningEffort.high || ReasoningEffort.max => 'HIGH',
                };
          if (level != null ||
              connection.thinkingMode != ThinkingMode.auto) {
            generation['thinkingConfig'] = {
              'thinkingLevel': ?level,
              'includeThoughts':
                  connection.thinkingMode != ThinkingMode.disabled,
            };
          }
        }
        if (generation.isNotEmpty) body['generationConfig'] = generation;
    }
    body.addAll(connection.extraBody);
    if (options != null && !options.isEmpty) {
      _options(body, connection, options);
    }
    return utf8.encode(jsonEncode(body));
  }

  static List<Map<String, Object?>> _nativeMessages(
    List<ChatMessage> messages, {
    required bool gemini,
  }) {
    final result = <Map<String, Object?>>[];
    final partsKey = gemini ? 'parts' : 'content';
    // Adjacent results form one user message, preserving parallel-call matching.
    var resultParts = <Object?>[];
    for (final m in messages) {
      if (m.toolCallId case final id?) {
        final name = m.toolName;
        if (id.isEmpty || name == null || name.isEmpty) {
          throw const ChatFailure(ChatFailureKind.invalidResponse);
        }
        if (resultParts.isEmpty) {
          resultParts = <Object?>[];
          result.add({'role': 'user', partsKey: resultParts});
        }
        resultParts.add(
          gemini
              ? {
                  'functionResponse': {
                    'id': id,
                    'name': name,
                    'response': {'result': _jsonResult(m.content)},
                  },
                }
              : {
                  'type': 'tool_result',
                  'tool_use_id': id,
                  'content': m.content,
                },
        );
        continue;
      }
      resultParts = <Object?>[];
      final parts = <Object?>[];
      if (m.role == ChatMessageRole.assistant && m.providerParts.isNotEmpty) {
        // Opaque signed thinking and exact provider block order are replayed.
        parts.addAll(m.providerParts);
      } else {
        if (m.content.isNotEmpty || m.images.isEmpty && m.toolCalls.isEmpty) {
          parts.add(
            gemini ? {'text': m.content} : {'type': 'text', 'text': m.content},
          );
        }
        for (final image in m.images) {
          parts.add(
            gemini
                ? {
                    'inline_data': {
                      'mime_type': 'image/jpeg',
                      'data': image.base64,
                    },
                  }
                : {
                    'type': 'image',
                    'source': {
                      'type': 'base64',
                      'media_type': 'image/jpeg',
                      'data': image.base64,
                    },
                  },
          );
        }
        for (final call in m.toolCalls) {
          final function = call['function'] as Map<String, Object?>;
          final arguments = jsonDecode(function['arguments']! as String);
          if (arguments is! Map<String, dynamic>) {
            throw const ChatFailure(ChatFailureKind.invalidResponse);
          }
          parts.add(
            gemini
                ? {
                    'functionCall': {
                      'id': call['id'],
                      'name': function['name'],
                      'args': arguments,
                    },
                    if (call['thoughtSignature'] != null)
                      'thoughtSignature': call['thoughtSignature'],
                  }
                : {
                    'type': 'tool_use',
                    'id': call['id'],
                    'name': function['name'],
                    'input': arguments,
                  },
          );
        }
      }
      result.add({
        'role': m.role == ChatMessageRole.assistant
            ? (gemini ? 'model' : 'assistant')
            : 'user',
        partsKey: parts,
      });
    }
    return result;
  }

  static Object? _jsonResult(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }

  static void _options(
    Map<String, Object?> body,
    ModelConnection connection,
    NyxGenerationOptions options,
  ) {
    final schema = options.jsonSchema;
    final functions = [
      for (final tool in options.tools)
        tool['function']! as Map<String, Object?>,
    ];
    final choice = options.toolChoice;
    switch (connection.protocol) {
      case ModelProtocol.openAiChat:
        body.addAll(options.toRequestBody());
      case ModelProtocol.anthropicMessages:
        if (schema != null) {
          final output = body['output_config'];
          body['output_config'] = {
            if (output is Map<String, Object?>) ...output,
            'format': {
              'type': 'json_schema',
              'schema': schema['schema'] ?? schema['value'],
            },
          };
        }
        if (functions.isNotEmpty) {
          body['tools'] = [
            for (final f in functions)
              {
                'name': f['name'],
                if (f['description'] != null) 'description': f['description'],
                'input_schema':
                    f['parameters'] ??
                    {'type': 'object', 'properties': <String, Object?>{}},
                if (f['strict'] != null) 'strict': f['strict'],
              },
          ];
          final forced = choice == 'required' || choice is Map;
          final thinking = body['thinking'];
          if (forced && thinking is Map && thinking['type'] != 'disabled') {
            // Extended thinking cannot be combined with forced tool selection.
            throw const ChatFailure(ChatFailureKind.unsupportedResponse);
          }
          body['tool_choice'] = choice is Map
              ? {'type': 'tool', 'name': (choice['function'] as Map)['name']}
              : {
                  'type': switch (choice) {
                    'required' => 'any',
                    'none' => 'none',
                    _ => 'auto',
                  },
                };
        }
      case ModelProtocol.geminiGenerateContent:
        if (schema != null) {
          final generation = body['generationConfig'];
          body['generationConfig'] = {
            if (generation is Map<String, Object?>) ...generation,
            'responseMimeType': 'application/json',
            'responseJsonSchema': schema['schema'] ?? schema['value'],
          };
        }
        if (functions.isNotEmpty) {
          // parametersJsonSchema retains standard JSON Schema rather than
          // incorrectly passing it as Gemini's restricted OpenAPI Schema.
          body['tools'] = [
            {
              'functionDeclarations': [
                for (final f in functions)
                  {
                    'name': f['name'],
                    if (f['description'] != null)
                      'description': f['description'],
                    if (f['parameters'] != null)
                      'parametersJsonSchema': f['parameters'],
                  },
              ],
            },
          ];
          body['toolConfig'] = {
            'functionCallingConfig': {
              'mode': switch (choice) {
                'none' => 'NONE',
                'required' => 'ANY',
                Map() => 'ANY',
                _ => 'AUTO',
              },
              if (choice is Map)
                'allowedFunctionNames': [(choice['function'] as Map)['name']],
            },
          };
        }
    }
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
