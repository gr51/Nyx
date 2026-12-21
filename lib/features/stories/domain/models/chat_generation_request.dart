// 定义无凭据的单轮生成选项、有序提示及按目标轮隔离的注入描述。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_message.dart';

/// A content block, or the single marker for the already assembled request.
final class ChatOrderedPrompt {
  const ChatOrderedPrompt({
    required this.id,
    required this.role,
    required this.content,
  }) : isHistory = false;

  const ChatOrderedPrompt.history({this.id = 'history'})
    : role = ChatMessageRole.system,
      content = '',
      isHistory = true;

  final String id;
  final ChatMessageRole role;
  final String content;
  final bool isHistory;

  @override
  String toString() => 'ChatOrderedPrompt(<redacted>)';
}

enum ChatInjectionPosition { before, after, atDepth }

final class ChatPromptInjection {
  const ChatPromptInjection({
    required this.id,
    required this.role,
    required this.content,
    this.position = ChatInjectionPosition.atDepth,
    this.depth = 0,
    this.once = false,
  });

  final String id;
  final ChatMessageRole role;
  final String content;
  final ChatInjectionPosition position;

  /// Zero is after the last message; larger values count from the end.
  final int depth;

  /// Consumed by the first accepted generation, even if it is later cancelled.
  final bool once;

  @override
  String toString() => 'ChatPromptInjection(<redacted>)';
}

/// Safe custom API subset. No endpoint, model, header or credential fields.
final class ChatCustomApiOptions {
  const ChatCustomApiOptions({this.sampling = const SamplingParameters()});

  final SamplingParameters sampling;
}

final class ChatGenerationRequest {
  factory ChatGenerationRequest({
    List<ChatOrderedPrompt>? orderedPrompts,
    Map<String, String> overrides = const {},
    List<ChatPromptInjection> injects = const [],
    ChatCustomApiOptions? customApi,
  }) {
    if ((orderedPrompts?.length ?? 0) > maxItems ||
        overrides.length > maxItems || injects.length > maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    return ChatGenerationRequest._(
      orderedPrompts: orderedPrompts == null
          ? null
          : List.unmodifiable(orderedPrompts),
      overrides: Map.unmodifiable(overrides),
      injects: List.unmodifiable(injects),
      customApi: customApi,
    );
  }

  const ChatGenerationRequest._({
    required this.orderedPrompts,
    required this.overrides,
    required this.injects,
    required this.customApi,
  });

  static const maxItems = 256;

  /// Replaces the outer request order. A history marker inserts the assembled
  /// preset/history at that point. No marker means a raw prompt request.
  final List<ChatOrderedPrompt>? orderedPrompts;

  /// Content replacements for named non-history ordered prompts only.
  final Map<String, String> overrides;
  final List<ChatPromptInjection> injects;
  final ChatCustomApiOptions? customApi;

  @override
  String toString() => 'ChatGenerationRequest(<redacted>)';
}
