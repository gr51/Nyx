// 有界解析流式聊天的独立正文与推理事件，处理字节分帧、完成证据和脱敏协议错误。
import 'dart:convert';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import 'chat_response_usage.dart';
import 'chat_tool_call_accumulator.dart';

/// Incremental, bounded parsing of a single OpenAI-compatible text choice.
///
/// Bytes are framed before decoding so neither split UTF-8 characters nor split
/// CRLF delimiters need an unbounded decoder/line-splitter buffer. Call [close]
/// at EOF: only a complete finish event or `[DONE]` proves completion.
final class ChatCompletionSseParser {
  ChatCompletionSseParser({
    this.maxResponseBytes = 4 * 1024 * 1024,
    this.maxEventBytes = 64 * 1024,
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
    this.usage,
    this.allowToolCalls = false,
  }) : assert(maxResponseBytes > 0),
       assert(maxEventBytes > 0),
       assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  final int maxResponseBytes;
  final int maxEventBytes;
  final int maxContentBytes;
  final int maxReasoningBytes;
  final ChatResponseUsage? usage;
  final bool allowToolCalls;
  late final _toolCalls = ChatToolCallAccumulator(maxBytes: maxContentBytes);
  String? _providerFinishReason;

  final _line = <int>[];
  final _data = StringBuffer();
  int _responseBytes = 0;
  int _eventBytes = 0;
  int _contentBytes = 0;
  int _reasoningBytes = 0;
  bool _afterCr = false;
  bool _firstLine = true;
  bool _hasData = false;
  bool _hasRefusal = false;
  bool _closed = false;
  bool _complete = false;
  String? _eventType;
  ChatFinishReason? _finishReason;

  bool get isComplete => _complete;

  Iterable<ChatGenerationEvent> add(List<int> chunk) sync* {
    if (_closed || _complete) return;
    if (chunk.length > maxResponseBytes - _responseBytes) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
    _responseBytes += chunk.length;
    for (final byte in chunk) {
      // CRLF is one logical newline, including when split across network chunks.
      if (_afterCr) {
        _afterCr = false;
        if (byte == 10) continue;
      }
      if (++_eventBytes > maxEventBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
      if (byte == 13 || byte == 10) {
        _afterCr = byte == 13;
        final line = _decodeLine();
        _line.clear();
        if (line.isEmpty) {
          yield* _dispatch();
          if (_complete) return;
        } else if (!line.startsWith(':')) {
          final colon = line.indexOf(':');
          final field = colon < 0 ? line : line.substring(0, colon);
          var value = colon < 0 ? '' : line.substring(colon + 1);
          if (value.startsWith(' ')) value = value.substring(1);
          if (field == 'data') {
            if (_hasData) _data.write('\n');
            _hasData = true;
            _data.write(value);
          } else if (field == 'event') {
            _eventType = value;
          }
        }
      } else {
        _line.add(byte);
      }
    }
  }

  Iterable<ChatGenerationEvent> close() sync* {
    if (_closed || _complete) return;
    _closed = true;
    // Validate a trailing partial UTF-8 sequence, but do not dispatch an SSE
    // event missing its blank-line terminator (even an unterminated [DONE]).
    if (_line.isNotEmpty) _decodeLine();
    if (_finishReason case final reason?) {
      yield _finish(reason);
      return;
    }
    throw const ChatFailure(ChatFailureKind.interrupted);
  }

  String _decodeLine() {
    try {
      final hasBom =
          _line.length >= 3 &&
          _line[0] == 0xef &&
          _line[1] == 0xbb &&
          _line[2] == 0xbf;
      var text = utf8.decode(_line);
      // utf8.decode 自动移除一个前导 BOM；只有流首允许移除，后续行须还原，
      // 否则 BOM-only 行会被误当作空行而提前派发尚未结束的事件。
      if (!_firstLine && hasBom) text = '\u{feff}$text';
      _firstLine = false;
      return text;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }

  Iterable<ChatGenerationEvent> _dispatch() sync* {
    final data = _data.toString();
    final hasData = _hasData;
    final eventType = _eventType;
    _data.clear();
    _hasData = false;
    _eventType = null;
    _eventBytes = 0;
    if (eventType == 'error') {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (!hasData || data.trim().isEmpty) return;
    if (data.trim() == '[DONE]') {
      yield _finish(_finishReason ?? ChatFinishReason.stop);
      return;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      // Never propagate parser diagnostics, which can contain response text.
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (decoded is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (decoded['error'] != null) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    usage?.observe(decoded);
    if (_finishReason != null) return;
    final choices = decoded['choices'];
    if (choices == null && decoded['usage'] is Map) return;
    if (choices is! List) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    // A usage-only chunk has no choices. Role-only and empty deltas below also
    // carry no text and must not be mistaken for the terminal event.
    if (choices.isEmpty) return;
    if (choices.length != 1) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    final choice = choices.single;
    if (choice is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if ((choice['index'] != null && choice['index'] != 0) ||
        choice['message'] != null) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    final finish = choice['finish_reason'];
    final ChatFinishReason? reason = switch (finish) {
      null || '' => null,
      'stop' => ChatFinishReason.stop,
      'length' => ChatFinishReason.length,
      'content_filter' => ChatFinishReason.contentFilter,
      'tool_calls' when allowToolCalls => ChatFinishReason.stop,
      String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
      _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
    };
    if (finish is String && finish.isNotEmpty) _providerFinishReason = finish;
    final delta = choice['delta'];
    if (delta == null && reason != null) {
      yield* _finishChoice(reason);
      return;
    }
    if (delta is! Map<String, dynamic>) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    final rawToolCalls = delta['tool_calls'];
    final hasToolCalls =
        rawToolCalls != null && !(rawToolCalls is List && rawToolCalls.isEmpty);
    if (_hasNonEmptyFunctionCall(delta['function_call']) ||
        !allowToolCalls && hasToolCalls) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    if (hasToolCalls) {
      _toolCalls.add(rawToolCalls, streaming: true);
    }
    if (delta['role'] != null && delta['role'] != 'assistant') {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    final content = delta['content'];
    final refusal = delta['refusal'];
    if ((content != null && content is! String) ||
        (refusal != null && refusal is! String)) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    // Decode/validate the whole event before exposing any text field. Each
    // field is already bounded by the event limit before its UTF-8 allocation.
    final texts = [
      if (content is String) content,
      if (refusal is String) refusal,
    ];
    var addedBytes = 0;
    for (final text in texts) {
      addedBytes += utf8.encode(text).length;
      if (addedBytes > maxContentBytes - _contentBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
    }
    // Some gateways use structured reasoning. Only a plain string is exposed;
    // all other shapes remain ignored metadata within the response/event caps.
    // A gateway mirroring one thought under both names must not double it, so
    // the first non-empty field wins.
    String? reasoning;
    for (final key in const ['reasoning_content', 'reasoning']) {
      if (delta[key] case final String text when text.isNotEmpty) {
        reasoning = text;
        break;
      }
    }
    var addedReasoningBytes = 0;
    if (reasoning != null) {
      addedReasoningBytes = utf8.encode(reasoning).length;
      if (addedReasoningBytes > maxReasoningBytes - _reasoningBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
    }
    _contentBytes += addedBytes;
    _reasoningBytes += addedReasoningBytes;
    if (refusal is String && refusal.isNotEmpty) _hasRefusal = true;
    if (reasoning != null) {
      yield ChatReasoningDelta(reasoning);
    }
    for (final text in texts) {
      if (text.isNotEmpty) yield ChatTextDelta(text);
    }
    if (reason != null) yield* _finishChoice(reason);
  }

  Iterable<ChatGenerationEvent> _finishChoice(ChatFinishReason reason) sync* {
    if (usage == null) {
      yield _finish(reason);
    } else {
      // OpenAI 的 usage 尾包在 finish_reason 之后、[DONE] 之前。
      _finishReason = reason;
    }
  }

  ChatCompleted _finish(ChatFinishReason reason) {
    // Refusal text is visible output, but still a filtered result, not an
    // ordinary successful answer. Preserve an explicit length/filter reason.
    if (_hasRefusal && reason == ChatFinishReason.stop) {
      reason = ChatFinishReason.contentFilter;
    }
    final toolCalls = _toolCalls.finish();
    if (_providerFinishReason == 'tool_calls' && toolCalls.isEmpty) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (_contentBytes == 0 && toolCalls.isEmpty) {
      throw ChatFailure(switch (reason) {
        ChatFinishReason.stop => ChatFailureKind.emptyResponse,
        ChatFinishReason.length => ChatFailureKind.length,
        ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
      });
    }
    _complete = true;
    return ChatCompleted(
      reason,
      toolCalls: toolCalls,
      providerFinishReason: _providerFinishReason,
    );
  }

  static bool _hasNonEmptyFunctionCall(Object? value) {
    if (value == null) return false;
    if (value is Map) {
      return value.values.any((v) => v != null && (v is! String || v.isNotEmpty));
    }
    return true;
  }
}
