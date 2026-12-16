// 严格解析有界的非流式聊天补全 JSON，并在完整校验后生成推理、正文与完成事件。
import 'dart:convert';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import 'chat_response_usage.dart';
import 'chat_tool_call_accumulator.dart';

/// Parses one complete OpenAI-compatible text choice returned as JSON.
///
/// The caller owns the response and body-size limits. This parser validates the
/// complete payload before returning any event so an invalid response cannot
/// expose an otherwise valid reasoning or text field.
final class ChatCompletionJsonParser {
  const ChatCompletionJsonParser({
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
    this.allowToolCalls = false,
  }) : assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  final int maxContentBytes;
  final int maxReasoningBytes;
  final bool allowToolCalls;

  List<ChatGenerationEvent> parse(List<int> bytes, {ChatResponseUsage? usage}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (decoded is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (decoded['error'] != null) {
      throw const ChatFailure(ChatFailureKind.request);
    }

    usage?.observe(decoded);
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (choices.length != 1) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    final choice = choices.single;
    if (choice is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    final message = choice['message'];
    if (message is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }

    final role = message['role'];
    if (role != null && role != 'assistant') {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    final rawToolCalls = message['tool_calls'];
    final hasToolCalls =
        rawToolCalls != null && !(rawToolCalls is List && rawToolCalls.isEmpty);
    if (_hasNonEmptyFunctionCall(message['function_call']) ||
        !allowToolCalls && hasToolCalls) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    final calls = ChatToolCallAccumulator(maxBytes: maxContentBytes);
    if (hasToolCalls) {
      calls.add(rawToolCalls, streaming: false);
    }
    final toolCalls = calls.finish();

    final content = _optionalString(message['content']);
    final refusal = _optionalString(message['refusal']);
    var contentBytes = 0;
    for (final text in [?content, ?refusal]) {
      contentBytes += utf8.encode(text).length;
      if (contentBytes > maxContentBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
    }

    // Gateways sometimes mirror one thought under both names. Ignore
    // non-string metadata, and expose only the first non-empty string.
    String? reasoning;
    for (final key in const ['reasoning_content', 'reasoning']) {
      if (message[key] case final String text when text.isNotEmpty) {
        reasoning = text;
        break;
      }
    }
    if (reasoning != null &&
        utf8.encode(reasoning).length > maxReasoningBytes) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }

    final finish = choice['finish_reason'];
    var reason = switch (finish) {
      null || '' => ChatFinishReason.stop,
      'stop' => ChatFinishReason.stop,
      'length' => ChatFinishReason.length,
      'content_filter' => ChatFinishReason.contentFilter,
      'tool_calls' when allowToolCalls && toolCalls.isNotEmpty =>
        ChatFinishReason.stop,
      String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
      _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
    };
    if (refusal != null &&
        refusal.isNotEmpty &&
        reason == ChatFinishReason.stop) {
      reason = ChatFinishReason.contentFilter;
    }

    return [
      if (reasoning != null) ChatReasoningDelta(reasoning),
      for (final text in [?content, ?refusal])
        if (text.isNotEmpty) ChatTextDelta(text),
      ChatCompleted(
        reason,
        toolCalls: toolCalls,
        providerFinishReason: finish is String && finish.isNotEmpty
            ? finish
            : null,
      ),
    ];
  }

  String? _optionalString(Object? value) {
    if (value == null) return null;
    if (value is String) return value;
    throw const ChatFailure(ChatFailureKind.invalidResponse);
  }

  static bool _hasNonEmptyFunctionCall(Object? value) {
    if (value == null) return false;
    if (value is Map) {
      return value.values.any((v) => v != null && (v is! String || v.isNotEmpty));
    }
    return true;
  }
}
