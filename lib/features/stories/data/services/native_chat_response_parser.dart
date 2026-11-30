// 有界解析 Anthropic 与 Gemini 的分片字节流和完整响应，分离推理并统一脱敏失败。
import 'dart:convert';

import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import 'chat_response_usage.dart';

final class NativeChatResponseParser {
  NativeChatResponseParser(
    this.protocol, {
    this.maxResponseBytes = 4 * 1024 * 1024,
    this.maxEventBytes = 64 * 1024,
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
    this.usage,
  }) : assert(maxResponseBytes > 0),
       assert(maxEventBytes > 0),
       assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  final ModelProtocol protocol;
  final ChatResponseUsage? usage;
  final int maxResponseBytes, maxEventBytes, maxContentBytes, maxReasoningBytes;
  final _line = <int>[];
  final _data = StringBuffer();
  int _total = 0, _event = 0, _content = 0, _reasoning = 0;
  bool _cr = false, _done = false, _firstLine = true, _hasData = false;
  String? _eventType;
  ChatFinishReason? _finishReason;

  Iterable<ChatGenerationEvent> add(List<int> bytes) sync* {
    if (_done) return;
    try {
      if (bytes.length > maxResponseBytes - _total) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
      _total += bytes.length;
      for (final byte in bytes) {
        if (_cr) {
          _cr = false;
          if (byte == 10) continue;
        }
        if (++_event > maxEventBytes) {
          throw const ChatFailure(ChatFailureKind.responseTooLarge);
        }
        if (byte == 10 || byte == 13) {
          _cr = byte == 13;
          final line = _decodeLine();
          _line.clear();
          if (line.isEmpty) {
            yield* _dispatch();
            if (_done) return;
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
    } on ChatFailure {
      _done = true;
      rethrow;
    } catch (_) {
      _done = true;
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }

  Iterable<ChatGenerationEvent> close() sync* {
    if (_done) return;
    _done = true;
    // EOF never dispatches a half event, but malformed trailing UTF-8 is still
    // a protocol failure rather than a diagnostic containing response bytes.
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
      var text = utf8.decode(_line, allowMalformed: false);
      // utf8.decode strips one leading BOM. Restore it outside the stream start
      // so a BOM-only line cannot dispatch an event as a false blank line.
      if (!_firstLine && hasBom) text = '\u{feff}$text';
      _firstLine = false;
      return text;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }

  Iterable<ChatGenerationEvent> _dispatch() sync* {
    final text = _data.toString();
    final type = _eventType;
    _data.clear();
    _hasData = false;
    _eventType = null;
    _event = 0;
    if (type == 'error') {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (text.trim().isEmpty) return;
    if (text.trim() == '[DONE]') {
      yield _finish(_finishReason ?? ChatFinishReason.stop);
      return;
    }
    final value = _nativeObject(jsonDecode(text));
    _checkNativeError(value);
    usage?.observe(value);
    if (_finishReason != null) return;
    final payload = switch (protocol) {
      ModelProtocol.openAiChat => throw const ChatFailure(
        ChatFailureKind.unsupportedResponse,
      ),
      ModelProtocol.anthropicMessages => _anthropicEvent(value),
      ModelProtocol.geminiGenerateContent => _geminiPayload(value),
    };
    final contentSize = utf8.encode(payload.content).length;
    final reasoningSize = utf8.encode(payload.thought).length;
    // Validate the entire event before exposing either channel.
    if (contentSize > maxContentBytes - _content ||
        reasoningSize > maxReasoningBytes - _reasoning) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
    _content += contentSize;
    _reasoning += reasoningSize;
    if (payload.thought.isNotEmpty) {
      yield ChatReasoningDelta(payload.thought);
    }
    if (payload.content.isNotEmpty) {
      yield ChatTextDelta(payload.content);
    }
    if (payload.finish case final reason?) {
      if (usage != null && protocol == ModelProtocol.geminiGenerateContent) {
        // Gemini 可在候选结束后另发一条只有用量的事件。
        _finishReason = reason;
      } else {
        yield _finish(reason);
      }
    }
  }

  ChatCompleted _finish(ChatFinishReason reason) {
    if (_content == 0) _emptyNativeResponse(reason);
    _done = true;
    return ChatCompleted(reason);
  }
}

final class NativeChatJsonParser {
  const NativeChatJsonParser({
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
  }) : assert(maxContentBytes > 0), assert(maxReasoningBytes > 0);

  final int maxContentBytes, maxReasoningBytes;

  /// The transport owns the complete response byte limit, as for OpenAI JSON.
  List<ChatGenerationEvent> parse(
    List<int> bytes,
    ModelProtocol protocol, {
    ChatResponseUsage? usage,
  }) {
    try {
      final value = _nativeObject(jsonDecode(utf8.decode(bytes)));
      _checkNativeError(value);
      usage?.observe(value, completeResponse: true);
      final payload = switch (protocol) {
        ModelProtocol.openAiChat => throw const ChatFailure(
          ChatFailureKind.unsupportedResponse,
        ),
        ModelProtocol.anthropicMessages => _anthropicBlocks(
          value['content'],
          finish: _anthropicReason(value['stop_reason']) ?? ChatFinishReason.stop,
        ),
        ModelProtocol.geminiGenerateContent => _geminiPayload(value),
      };
      if (utf8.encode(payload.content).length > maxContentBytes ||
          utf8.encode(payload.thought).length > maxReasoningBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
      final reason = payload.finish ?? ChatFinishReason.stop;
      if (payload.content.isEmpty) _emptyNativeResponse(reason);
      return [
        if (payload.thought.isNotEmpty) ChatReasoningDelta(payload.thought),
        ChatTextDelta(payload.content),
        ChatCompleted(reason),
      ];
    } on ChatFailure {
      rethrow;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }
}

final class _NativePayload {
  const _NativePayload({this.content = '', this.thought = '', this.finish});
  final String content, thought;
  final ChatFinishReason? finish;
}

Map<String, dynamic> _nativeObject(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const ChatFailure(ChatFailureKind.invalidResponse);
}

String _nativeText(Object? value) {
  if (value is String) return value;
  throw const ChatFailure(ChatFailureKind.invalidResponse);
}

void _checkNativeError(Map<String, dynamic> value) {
  if (value['error'] != null || value['type'] == 'error') {
    throw const ChatFailure(ChatFailureKind.request);
  }
}

_NativePayload _anthropicEvent(Map<String, dynamic> value) {
  switch (value['type']) {
    case 'content_block_start':
      return _anthropicBlocks([value['content_block']]);
    case 'content_block_delta':
      final delta = _nativeObject(value['delta']);
      return switch (delta['type']) {
        'text_delta' => _NativePayload(content: _nativeText(delta['text'])),
        'thinking_delta' => _NativePayload(thought: _nativeText(delta['thinking'])),
        'signature_delta' || 'citations_delta' => const _NativePayload(),
        _ => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
      };
    case 'message_delta':
      final delta = _nativeObject(value['delta']);
      return _NativePayload(finish: _anthropicReason(delta['stop_reason']));
    case 'message_stop':
      return const _NativePayload(finish: ChatFinishReason.stop);
    case 'ping' || 'message_start' || 'content_block_stop':
      return const _NativePayload();
    case String():
      // Future lifecycle events are metadata, never completion evidence.
      // Unknown content blocks/deltas still fail instead of losing output.
      return const _NativePayload();
    default:
      throw const ChatFailure(ChatFailureKind.invalidResponse);
  }
}

_NativePayload _anthropicBlocks(Object? raw, {ChatFinishReason? finish}) {
  if (raw is! List) {
    throw const ChatFailure(ChatFailureKind.invalidResponse);
  }
  final content = StringBuffer(), thought = StringBuffer();
  for (final item in raw) {
    final block = _nativeObject(item);
    switch (block['type']) {
      case 'text':
        content.write(_nativeText(block['text']));
      case 'thinking':
        thought.write(_nativeText(block['thinking']));
      case 'redacted_thinking':
        // Opaque encrypted thinking is never body or visible reasoning.
        break;
      case String():
        throw const ChatFailure(ChatFailureKind.unsupportedResponse);
      default:
        throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }
  return _NativePayload(
    content: content.toString(),
    thought: thought.toString(),
    finish: finish,
  );
}

ChatFinishReason? _anthropicReason(Object? value) => switch (value) {
  null => null,
  'end_turn' || 'stop_sequence' || 'pause_turn' => ChatFinishReason.stop,
  'max_tokens' => ChatFinishReason.length,
  'refusal' => ChatFinishReason.contentFilter,
  String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
  _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
};

_NativePayload _geminiPayload(Map<String, dynamic> value) {
  final feedback = value['promptFeedback'];
  if (feedback != null) {
    final blockReason = _nativeObject(feedback)['blockReason'];
    if (blockReason != null && blockReason != 'BLOCK_REASON_UNSPECIFIED') {
      _nativeText(blockReason);
      throw const ChatFailure(ChatFailureKind.contentFilter);
    }
  }
  final candidates = value['candidates'];
  if (candidates is! List) {
    // Native streaming may emit a final usage-only envelope.
    if (candidates == null && value['usageMetadata'] is Map) {
      return const _NativePayload();
    }
    throw const ChatFailure(ChatFailureKind.invalidResponse);
  }
  if (candidates.length > 1) {
    throw const ChatFailure(ChatFailureKind.unsupportedResponse);
  }
  if (candidates.isEmpty) return const _NativePayload();
  final candidate = _nativeObject(candidates.single);
  if (candidate['index'] != null && candidate['index'] != 0) {
    throw const ChatFailure(ChatFailureKind.unsupportedResponse);
  }
  final finish = _geminiReason(candidate['finishReason']);
  final content = StringBuffer(), thought = StringBuffer();
  final rawContent = candidate['content'];
  if (rawContent != null) {
    final message = _nativeObject(rawContent);
    if (message['role'] != null && message['role'] != 'model') {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    final parts = message['parts'];
    if (parts is! List) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    for (final item in parts) {
      final part = _nativeObject(item);
      if (part['text'] == null) {
        throw const ChatFailure(ChatFailureKind.unsupportedResponse);
      }
      if (part['thought'] != null && part['thought'] is! bool) {
        throw const ChatFailure(ChatFailureKind.invalidResponse);
      }
      (part['thought'] == true ? thought : content).write(_nativeText(part['text']));
    }
  } else if (finish == null) {
    throw const ChatFailure(ChatFailureKind.invalidResponse);
  }
  return _NativePayload(
    content: content.toString(),
    thought: thought.toString(),
    finish: finish,
  );
}

ChatFinishReason? _geminiReason(Object? value) => switch (value) {
  null => null,
  'STOP' => ChatFinishReason.stop,
  'MAX_TOKENS' => ChatFinishReason.length,
  'SAFETY' ||
  'RECITATION' ||
  'BLOCKLIST' ||
  'PROHIBITED_CONTENT' ||
  'SPII' ||
  'IMAGE_SAFETY' ||
  'IMAGE_PROHIBITED_CONTENT' ||
  'MODEL_ARMOR' =>
    ChatFinishReason.contentFilter,
  String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
  _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
};

Never _emptyNativeResponse(ChatFinishReason reason) =>
    throw ChatFailure(switch (reason) {
      ChatFinishReason.stop => ChatFailureKind.emptyResponse,
      ChatFinishReason.length => ChatFailureKind.length,
      ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
    });
