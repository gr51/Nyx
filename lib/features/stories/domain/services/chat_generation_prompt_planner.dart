// 分离外部提示与可信历史的有界预算，并稳定合并覆盖及深度注入。
import 'dart:convert';

import '../models/chat_failure.dart';
import '../models/chat_generation_request.dart';
import '../models/chat_message.dart';

final class ChatGenerationPromptPlanner {
  const ChatGenerationPromptPlanner();

  static const maxItems = ChatGenerationRequest.maxItems;
  static const maxPromptBytes = 256 * 1024;
  static const maxTotalBytes = 512 * 1024;
  // Content alone cannot exceed the native transport's 1 MiB JSON budget.
  // JSON framing/escaping and provider fields remain the transport's concern.
  static const maxAssembledBytes = 1024 * 1024;
  // Even an empty serialized chat message needs at least 29 bytes.
  static const maxAssembledMessages = maxAssembledBytes ~/ 29;
  static const maxIdLength = 128;
  static const maxDepth = 10000;

  static void validateId(String id) {
    if (id.length > maxIdLength) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    if (id.isEmpty || !RegExp(r'^[a-zA-Z0-9_.:-]+$').hasMatch(id)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
  }

  static int contentBytes(String text) {
    // The code unit bound prevents a large temporary encoding allocation.
    if (text.length > maxPromptBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final size = utf8.encode(text).length;
    if (size > maxPromptBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    return size;
  }

  static int validateInjection(ChatPromptInjection value) {
    validateId(value.id);
    if (value.depth > maxDepth) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    if (value.depth < 0 ||
        (value.position != ChatInjectionPosition.atDepth && value.depth != 0)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return contentBytes(value.content);
  }

  List<ChatMessage> assemble({
    required List<ChatMessage> messages,
    required ChatGenerationRequest request,
    List<ChatPromptInjection> registered = const [],
    // Only the host may opt in for messages already assembled from its session
    // and preset. This never changes the limits on request/registered input.
    bool trustedHistory = false,
  }) {
    final prompts = request.orderedPrompts;
    if ((prompts?.length ?? 0) > maxItems ||
        request.overrides.length > maxItems ||
        request.injects.length + registered.length > maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    var bytes = 0;
    void count(String text) {
      bytes += contentBytes(text);
      if (bytes > maxTotalBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
    }

    final ids = <String>{};
    var histories = 0;
    for (final prompt in prompts ?? const <ChatOrderedPrompt>[]) {
      validateId(prompt.id);
      if (!ids.add(prompt.id)) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      if (prompt.isHistory) {
        histories++;
      }
      count(prompt.content);
    }
    if (histories > 1 || request.customApi?.sampling.isValid == false) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    final usesHistory = prompts == null || histories == 1;
    final messageLimit = trustedHistory ? maxAssembledMessages : maxItems;
    if (usesHistory && messages.length > messageLimit) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    if (usesHistory && !trustedHistory) {
      for (final message in messages) {
        count(message.content);
      }
    }
    for (final entry in request.overrides.entries) {
      validateId(entry.key);
      if (prompts == null || !prompts.any(
        (prompt) => prompt.id == entry.key && !prompt.isHistory,
      )) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      count(entry.value);
    }
    final injections = [...registered, ...request.injects];
    final injectionIds = <String>{};
    for (final injection in injections) {
      bytes += validateInjection(injection);
      if (bytes > maxTotalBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      if (!injectionIds.add(injection.id)) {
        throw const ChatFailure(ChatFailureKind.request);
      }
    }
    // The history marker expands trusted host messages; it does not grant
    // additional slots to external content blocks or injections.
    if ((prompts?.where((prompt) => !prompt.isHistory).length ?? 0) +
        injections.length > maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final base = prompts == null ? messages : <ChatMessage>[
      for (final prompt in prompts)
        if (prompt.isHistory)
          ...messages
        else
          ChatMessage(
            role: prompt.role,
            content: request.overrides[prompt.id] ?? prompt.content,
          ),
    ];
    final result = <ChatMessage>[];
    var assembledBytes = 0;
    void add(ChatMessage message) {
      if (result.length >= messageLimit) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      assembledBytes += _assembledContentBytes(message.content);
      for (final image in message.images) {
        assembledBytes += image.base64Length + 160;
      }
      if (assembledBytes > maxAssembledBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      result.add(message);
    }
    void inject(ChatPromptInjection injection) {
      add(ChatMessage(role: injection.role, content: injection.content));
    }
    for (final injection in injections) {
      if (injection.position == ChatInjectionPosition.before) {
        inject(injection);
      }
    }
    for (var index = 0; index <= base.length; index++) {
      for (final injection in injections) {
        if (injection.position == ChatInjectionPosition.atDepth &&
            base.length - injection.depth.clamp(0, base.length) == index) {
          inject(injection);
        }
      }
      if (index < base.length) {
        add(base[index]);
      }
    }
    for (final injection in injections) {
      if (injection.position == ChatInjectionPosition.after) {
        inject(injection);
      }
    }
    if (result.isEmpty) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return List.unmodifiable(result);
  }

  static int _assembledContentBytes(String text) {
    if (text.length > maxAssembledBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final bytes = utf8.encode(text).length;
    if (bytes > maxAssembledBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    return bytes;
  }
}
