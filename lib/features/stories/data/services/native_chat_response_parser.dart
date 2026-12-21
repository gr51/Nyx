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
    this.allowToolCalls = false,
  }) : assert(maxResponseBytes > 0),
       assert(maxEventBytes > 0),
       assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  final ModelProtocol protocol;
  final ChatResponseUsage? usage;
  final bool allowToolCalls;
  late final _anthropic = _AnthropicTurn(allowToolCalls: allowToolCalls);
  final _toolCalls = <Map<String, Object?>>[];
  final _providerParts = <Map<String, Object?>>[];
  String? _providerFinishReason;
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
      ModelProtocol.anthropicMessages => _anthropic.add(value),
      ModelProtocol.geminiGenerateContent => _geminiPayload(
        value,
        allowToolCalls: allowToolCalls,
        callOffset: _toolCalls.length,
      ),
    };
    _toolCalls.addAll(payload.toolCalls);
    _providerParts.addAll(payload.providerParts);
    _providerFinishReason =
        payload.providerFinishReason ?? _providerFinishReason;
    if (_toolCalls.length > 64) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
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
      // Continue reading lifecycle/usage envelopes after completion evidence.
      _finishReason = reason;
    }
  }

  ChatCompleted _finish(ChatFinishReason reason) {
    final payload = protocol == ModelProtocol.anthropicMessages
        ? _anthropic.finish(reason)
        : _NativePayload(toolCalls: _toolCalls, providerParts: _providerParts);
    if (_content == 0 && payload.toolCalls.isEmpty) {
      _emptyNativeResponse(reason);
    }
    _validateNativeCalls(payload.toolCalls);
    _done = true;
    return ChatCompleted(
      reason,
      toolCalls: payload.toolCalls,
      providerParts: payload.providerParts,
      providerFinishReason: _providerFinishReason,
    );
  }
}

final class NativeChatJsonParser {
  const NativeChatJsonParser({
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
    this.allowToolCalls = false,
  }) : assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  final int maxContentBytes, maxReasoningBytes;
  final bool allowToolCalls;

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
          allowToolCalls: allowToolCalls,
          finish:
              _anthropicReason(value['stop_reason']) ?? ChatFinishReason.stop,
          providerFinishReason: value['stop_reason'] as String?,
        ),
        ModelProtocol.geminiGenerateContent => _geminiPayload(
          value,
          allowToolCalls: allowToolCalls,
        ),
      };
      if (utf8.encode(payload.content).length > maxContentBytes ||
          utf8.encode(payload.thought).length > maxReasoningBytes) {
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      }
      final reason = payload.finish ?? ChatFinishReason.stop;
      if (payload.content.isEmpty && payload.toolCalls.isEmpty) {
        _emptyNativeResponse(reason);
      }
      _validateNativeCalls(payload.toolCalls);
      return [
        if (payload.thought.isNotEmpty) ChatReasoningDelta(payload.thought),
        if (payload.content.isNotEmpty) ChatTextDelta(payload.content),
        ChatCompleted(
          reason,
          toolCalls: payload.toolCalls,
          providerParts: payload.providerParts,
          providerFinishReason: payload.providerFinishReason,
        ),
      ];
    } on ChatFailure {
      rethrow;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }
}

final class _NativePayload {
  const _NativePayload({
    this.content = '',
    this.thought = '',
    this.finish,
    this.toolCalls = const [],
    this.providerParts = const [],
    this.providerFinishReason,
  });
  final String content, thought;
  final ChatFinishReason? finish;
  final List<Map<String, Object?>> toolCalls, providerParts;
  final String? providerFinishReason;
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

/// Keeps the original ordered content blocks, including opaque signatures,
/// instead of reconstructing signed thinking from display-only deltas.
final class _AnthropicTurn {
  _AnthropicTurn({required this.allowToolCalls});
  final bool allowToolCalls;
  final _blocks = <int, Map<String, dynamic>>{};
  final _inputs = <int, StringBuffer>{};

  _NativePayload add(Map<String, dynamic> value) {
    switch (value['type']) {
      case 'content_block_start':
        final index = value['index'];
        if (index is! int ||
            index < 0 ||
            index > 255 ||
            _blocks.containsKey(index)) {
          throw const ChatFailure(ChatFailureKind.invalidResponse);
        }
        final block = Map<String, dynamic>.from(
          _nativeObject(value['content_block']),
        );
        _blocks[index] = block;
        if (block['type'] == 'tool_use') {
          if (!allowToolCalls) {
            throw const ChatFailure(ChatFailureKind.unsupportedResponse);
          }
          _inputs[index] = StringBuffer();
          return const _NativePayload();
        }
        return _anthropicBlocks([block], allowToolCalls: allowToolCalls);
      case 'content_block_delta':
        final block = _blocks[value['index']];
        if (block == null) {
          throw const ChatFailure(ChatFailureKind.invalidResponse);
        }
        final delta = _nativeObject(value['delta']);
        switch (delta['type']) {
          case 'text_delta':
            final text = _nativeText(delta['text']);
            block['text'] = '${block['text'] ?? ''}$text';
            return _NativePayload(content: text);
          case 'thinking_delta':
            final text = _nativeText(delta['thinking']);
            block['thinking'] = '${block['thinking'] ?? ''}$text';
            return _NativePayload(thought: text);
          case 'signature_delta':
            block['signature'] =
                '${block['signature'] ?? ''}${_nativeText(delta['signature'])}';
          case 'input_json_delta':
            final buffer = _inputs[value['index']];
            if (buffer == null) {
              throw const ChatFailure(ChatFailureKind.invalidResponse);
            }
            buffer.write(_nativeText(delta['partial_json']));
          case 'citations_delta':
            final citations =
                block.putIfAbsent('citations', () => <Object?>[]) as List;
            citations.add(delta['citation']);
          default:
            throw const ChatFailure(ChatFailureKind.unsupportedResponse);
        }
        return const _NativePayload();
      case 'message_delta':
        final delta = _nativeObject(value['delta']);
        return _NativePayload(
          finish: _anthropicReason(delta['stop_reason']),
          providerFinishReason: delta['stop_reason'] as String?,
        );
      case 'message_stop':
        return const _NativePayload(finish: ChatFinishReason.stop);
      case String():
        return const _NativePayload();
      default:
        throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }

  _NativePayload finish(ChatFinishReason reason) {
    for (final entry in _inputs.entries) {
      if (entry.value.isEmpty) continue;
      try {
        _blocks[entry.key]!['input'] = _nativeObject(
          jsonDecode(entry.value.toString()),
        );
      } on FormatException {
        if (reason != ChatFinishReason.stop) return const _NativePayload();
        throw const ChatFailure(ChatFailureKind.invalidResponse);
      }
    }
    final indexes = _blocks.keys.toList()..sort();
    return _anthropicBlocks(
      [for (final index in indexes) _blocks[index]],
      allowToolCalls: allowToolCalls,
      finish: reason,
    );
  }
}

_NativePayload _anthropicBlocks(
  Object? raw, {
  ChatFinishReason? finish,
  bool allowToolCalls = false,
  String? providerFinishReason,
}) {
  if (raw is! List) throw const ChatFailure(ChatFailureKind.invalidResponse);
  final content = StringBuffer(), thought = StringBuffer();
  final calls = <Map<String, Object?>>[], parts = <Map<String, Object?>>[];
  for (final item in raw) {
    final block = _nativeObject(item);
    parts.add(block);
    switch (block['type']) {
      case 'text':
        content.write(_nativeText(block['text']));
      case 'thinking':
        thought.write(_nativeText(block['thinking']));
      case 'redacted_thinking':
        break;
      case 'tool_use':
        if (!allowToolCalls) {
          throw const ChatFailure(ChatFailureKind.unsupportedResponse);
        }
        calls.add({
          'id': _nativeText(block['id']),
          'type': 'function',
          'function': {
            'name': _nativeText(block['name']),
            'arguments': jsonEncode(_nativeObject(block['input'])),
          },
        });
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
    toolCalls: calls,
    providerParts: parts,
    providerFinishReason: providerFinishReason,
  );
}

ChatFinishReason? _anthropicReason(Object? value) => switch (value) {
  null => null,
  'end_turn' ||
  'stop_sequence' ||
  'pause_turn' ||
  'tool_use' => ChatFinishReason.stop,
  'max_tokens' => ChatFinishReason.length,
  'refusal' => ChatFinishReason.contentFilter,
  String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
  _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
};

_NativePayload _geminiPayload(
  Map<String, dynamic> value, {
  bool allowToolCalls = false,
  int callOffset = 0,
}) {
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
  final calls = <Map<String, Object?>>[],
      providerParts = <Map<String, Object?>>[];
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
      providerParts.add(part);
      if (part['functionCall'] case final rawCall?) {
        if (!allowToolCalls) {
          throw const ChatFailure(ChatFailureKind.unsupportedResponse);
        }
        final call = _nativeObject(rawCall);
        calls.add({
          'id': call['id'] ?? 'nyx-gemini-${callOffset + calls.length}',
          'type': 'function',
          'function': {
            'name': _nativeText(call['name']),
            'arguments': jsonEncode(
              call['args'] == null
                  ? <String, Object?>{}
                  : _nativeObject(call['args']),
            ),
          },
          if (part['thoughtSignature'] != null)
            'thoughtSignature': part['thoughtSignature'],
        });
        continue;
      }
      if (part['text'] == null) {
        // Signature-only parts are opaque metadata required for continuation.
        if (part['thoughtSignature'] != null && part.length == 1) continue;
        throw const ChatFailure(ChatFailureKind.unsupportedResponse);
      }
      if (part['thought'] != null && part['thought'] is! bool) {
        throw const ChatFailure(ChatFailureKind.invalidResponse);
      }
      (part['thought'] == true ? thought : content).write(
        _nativeText(part['text']),
      );
    }
  } else if (finish == null) {
    throw const ChatFailure(ChatFailureKind.invalidResponse);
  }
  return _NativePayload(
    content: content.toString(),
    thought: thought.toString(),
    finish: finish,
    toolCalls: calls,
    providerParts: providerParts,
    providerFinishReason: candidate['finishReason'] as String?,
  );
}

void _validateNativeCalls(List<Map<String, Object?>> calls) {
  if (calls.length > 64) {
    throw const ChatFailure(ChatFailureKind.responseTooLarge);
  }
  final ids = <String>{};
  for (final call in calls) {
    final id = call['id'];
    final function = call['function'] as Map<String, Object?>;
    final name = function['name'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 256 ||
        !ids.add(id) ||
        name is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(name)) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }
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
  'MODEL_ARMOR' => ChatFinishReason.contentFilter,
  String() => throw const ChatFailure(ChatFailureKind.unsupportedResponse),
  _ => throw const ChatFailure(ChatFailureKind.invalidResponse),
};

Never _emptyNativeResponse(ChatFinishReason reason) =>
    throw ChatFailure(switch (reason) {
      ChatFinishReason.stop => ChatFailureKind.emptyResponse,
      ChatFinishReason.length => ChatFailureKind.length,
      ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
    });
