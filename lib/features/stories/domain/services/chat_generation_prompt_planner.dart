// 校验单轮提示的数量和字节预算，并以稳定顺序合并覆盖及深度注入。
import 'dart:convert';

import '../models/chat_failure.dart';
import '../models/chat_generation_request.dart';
import '../models/chat_message.dart';

final class ChatGenerationPromptPlanner {
  const ChatGenerationPromptPlanner();

  static const maxItems = ChatGenerationRequest.maxItems;
  static const maxPromptBytes = 256 * 1024;
  static const maxTotalBytes = 512 * 1024;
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
  }) {
    final prompts = request.orderedPrompts;
    if (messages.length > maxItems || (prompts?.length ?? 0) > maxItems ||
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

    for (final message in messages) {
      count(message.content);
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
    void add(ChatMessage message) {
      if (result.length >= maxItems) {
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
}
