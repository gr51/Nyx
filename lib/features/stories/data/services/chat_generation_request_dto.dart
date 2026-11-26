// 严格解析生成兼容输入的安全子集，拒绝路由、URL、请求头、模型及凭据字段。
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/services/chat_generation_prompt_planner.dart';

/// Transient RPC input, not a persisted document or an upstream TH schema.
/// Unknown keys fail closed, including custom API URL/key/model/header fields.
final class ChatGenerationRequestDto {
  const ChatGenerationRequestDto();

  ChatGenerationRequest decode(Object? input) {
    final root = _map(input, const {
      'ordered_prompts', 'overrides', 'injects', 'custom_api',
    });
    var bytes = 0;
    String content(Object? value) {
      final text = _string(value);
      bytes += ChatGenerationPromptPlanner.contentBytes(text);
      if (bytes > ChatGenerationPromptPlanner.maxTotalBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      return text;
    }

    List<ChatOrderedPrompt>? prompts;
    if (root.containsKey('ordered_prompts')) {
      prompts = [];
      for (final value in _list(root['ordered_prompts'])) {
        final prompt = _map(value, const {'id', 'role', 'content', 'history'});
        final id = _id(prompt['id']);
        if (prompt['history'] == true) {
          if (prompt.length != 2) {
            throw const ChatFailure(ChatFailureKind.request);
          }
          prompts.add(ChatOrderedPrompt.history(id: id));
        } else {
          if (prompt.containsKey('history') || prompt.length != 3) {
            throw const ChatFailure(ChatFailureKind.request);
          }
          prompts.add(ChatOrderedPrompt(
            id: id,
            role: _role(prompt['role']),
            content: content(prompt['content']),
          ));
        }
      }
    }
    final overrides = <String, String>{};
    if (root.containsKey('overrides')) {
      final raw = root['overrides'];
      if (raw is! Map<String, Object?>) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      if (raw.length > ChatGenerationRequest.maxItems) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      for (final entry in raw.entries) {
        overrides[_id(entry.key)] = content(entry.value);
      }
    }
    final injects = <ChatPromptInjection>[];
    if (root.containsKey('injects')) {
      for (final value in _list(root['injects'])) {
        final injection = _map(value, const {
          'id', 'role', 'content', 'position', 'depth', 'once',
        });
        final position = switch (injection['position']) {
          null => ChatInjectionPosition.atDepth,
          'before' => ChatInjectionPosition.before,
          'after' => ChatInjectionPosition.after,
          'at_depth' => ChatInjectionPosition.atDepth,
          _ => throw const ChatFailure(ChatFailureKind.request),
        };
        final depth = injection['depth'] ?? 0;
        final once = injection['once'] ?? false;
        if (depth is! int || once is! bool) {
          throw const ChatFailure(ChatFailureKind.request);
        }
        final result = ChatPromptInjection(
          id: _id(injection['id']),
          role: _role(injection['role']),
          content: content(injection['content']),
          position: position,
          depth: depth,
          once: once,
        );
        ChatGenerationPromptPlanner.validateInjection(result);
        injects.add(result);
      }
    }
    ChatCustomApiOptions? custom;
    if (root.containsKey('custom_api')) {
      final api = _map(root['custom_api'], const {
        'temperature', 'top_p', 'frequency_penalty', 'presence_penalty',
        'max_tokens', 'omit_max_tokens',
      });
      final maxTokens = switch (api['max_tokens']) {
        null => null,
        int value => value,
        _ => throw const ChatFailure(ChatFailureKind.request),
      };
      final omit = api['omit_max_tokens'] ?? false;
      if (omit is! bool) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      final sampling = SamplingParameters(
        temperature: _number(api['temperature']),
        topP: _number(api['top_p']),
        frequencyPenalty: _number(api['frequency_penalty']),
        presencePenalty: _number(api['presence_penalty']),
        maxTokens: maxTokens,
        omitMaxTokens: omit,
      );
      if (!sampling.isValid) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      custom = ChatCustomApiOptions(sampling: sampling);
    }
    return ChatGenerationRequest(
      orderedPrompts: prompts,
      overrides: overrides,
      injects: injects,
      customApi: custom,
    );
  }

  static Map<String, Object?> _map(Object? input, Set<String> allowed) {
    if (input is! Map<String, Object?>) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (input.length > ChatGenerationRequest.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    for (final key in input.keys) {
      if (!allowed.contains(key)) {
        throw const ChatFailure(ChatFailureKind.request);
      }
    }
    return input;
  }

  static List<Object?> _list(Object? input) {
    if (input is! List<Object?>) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (input.length > ChatGenerationRequest.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    return input;
  }

  static String _string(Object? input) {
    if (input is! String) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return input;
  }

  static String _id(Object? input) {
    final id = _string(input);
    ChatGenerationPromptPlanner.validateId(id);
    return id;
  }

  static ChatMessageRole _role(Object? input) => switch (input) {
    'system' => ChatMessageRole.system,
    'user' => ChatMessageRole.user,
    'assistant' => ChatMessageRole.assistant,
    _ => throw const ChatFailure(ChatFailureKind.request),
  };

  static double? _number(Object? input) {
    if (input == null) {
      return null;
    }
    if (input is! num || !input.isFinite) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return input.toDouble();
  }
}
