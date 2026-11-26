// 增量解析 Anthropic 和 Gemini SSE/JSON 响应并分离正文、推理与终态。
import 'dart:convert';

import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';

final class NativeChatResponseParser {
  NativeChatResponseParser(
    this.protocol, {
    this.maxResponseBytes = 4 * 1024 * 1024,
    this.maxEventBytes = 64 * 1024,
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
  });
  final ModelProtocol protocol;
  final int maxResponseBytes, maxEventBytes, maxContentBytes, maxReasoningBytes;
  final _line = <int>[];
  final _data = StringBuffer();
  int _total = 0, _event = 0, _content = 0, _reasoning = 0;
  bool _cr = false, _done = false, _complete = false;

  Iterable<ChatGenerationEvent> add(List<int> bytes) sync* {
    if (_done) return;
    if (bytes.length > maxResponseBytes - _total)
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    _total += bytes.length;
    for (final b in bytes) {
      if (_cr) {
        _cr = false;
        if (b == 10) continue;
      }
      if (++_event > maxEventBytes)
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      if (b == 10 || b == 13) {
        _cr = b == 13;
        final line = utf8.decode(_line, allowMalformed: false);
        _line.clear();
        if (line.isEmpty) {
          yield* _dispatch();
          if (_done) return;
        } else if (line.startsWith('data:')) {
          if (_data.length > 0) _data.write('\n');
          _data.write(line.substring(line.startsWith('data: ') ? 6 : 5));
        }
      } else {
        _line.add(b);
      }
    }
  }

  Iterable<ChatGenerationEvent> close() sync* {
    if (_done || _complete) return;
    throw const ChatFailure(ChatFailureKind.interrupted);
  }

  Iterable<ChatGenerationEvent> _dispatch() sync* {
    final text = _data.toString();
    _data.clear();
    _event = 0;
    if (text.isEmpty) return;
    if (text.trim() == '[DONE]') {
      yield* _finish();
      return;
    }
    final Object? value;
    try {
      value = jsonDecode(text);
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
    if (value is! Map<String, dynamic>)
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    if (value['error'] != null || value['type'] == 'error') {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (value['error'] != null)
      throw const ChatFailure(ChatFailureKind.request);
    String? content, thought;
    bool finish = false;
    ChatFinishReason reason = ChatFinishReason.stop;
    switch (protocol) {
      case ModelProtocol.openAiChat:
        throw const ChatFailure(ChatFailureKind.unsupportedResponse);
      case ModelProtocol.anthropicMessages:
        final type = value['type'];
        if (type == 'content_block_delta') {
          final delta = value['delta'];
          if (delta is! Map<String, dynamic>)
            throw const ChatFailure(ChatFailureKind.invalidResponse);
          if (delta['type'] == 'text_delta' && delta['text'] is String)
            content = delta['text'] as String;
          if (delta['type'] == 'thinking_delta' && delta['thinking'] is String)
            thought = delta['thinking'] as String;
        } else if (type == 'message_delta') {
          final stop = (value['delta'] as Map?)?['stop_reason'];
          if (stop != null) {
            finish = true;
            reason = stop == 'max_tokens'
                ? ChatFinishReason.length
                : stop == 'refusal'
                ? ChatFinishReason.contentFilter
                : ChatFinishReason.stop;
          }
        } else if (type == 'message_stop') {
          finish = true;
        }
      case ModelProtocol.geminiGenerateContent:
        final candidates = value['candidates'];
        if (candidates is! List || candidates.length > 1)
          throw ChatFailure(
            candidates is List && candidates.length > 1
                ? ChatFailureKind.unsupportedResponse
                : ChatFailureKind.invalidResponse,
          );
        if (candidates.isNotEmpty) {
          final candidate = candidates.single;
          if (candidate is! Map)
            throw const ChatFailure(ChatFailureKind.invalidResponse);
          final parts = (candidate['content'] as Map?)?['parts'];
          if (parts is! List)
            throw const ChatFailure(ChatFailureKind.invalidResponse);
          final texts = <String>[];
          final thoughts = <String>[];
          for (final part in parts) {
            if (part is Map && part['text'] is String) {
              ((part['thought'] == true) ? thoughts : texts).add(
                part['text'] as String,
              );
            }
          }
          content = texts.join();
          thought = thoughts.join();
          final finishReason = candidate['finishReason'];
          if (finishReason != null) {
            finish = true;
            reason = finishReason == 'MAX_TOKENS'
                ? ChatFinishReason.length
                : finishReason == 'SAFETY' || finishReason == 'RECITATION'
                ? ChatFinishReason.contentFilter
                : ChatFinishReason.stop;
          }
        }
    }
    if (thought != null && thought.isNotEmpty) {
      final size = utf8.encode(thought).length;
      if (size > maxReasoningBytes - _reasoning)
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      _reasoning += size;
      yield ChatReasoningDelta(thought);
    }
    if (content != null && content.isNotEmpty) {
      final size = utf8.encode(content).length;
      if (size > maxContentBytes - _content)
        throw const ChatFailure(ChatFailureKind.responseTooLarge);
      _content += size;
      yield ChatTextDelta(content);
    }
    if (finish) {
      yield* _finish(reason);
    }
  }

  Iterable<ChatGenerationEvent> _finish([
    ChatFinishReason reason = ChatFinishReason.stop,
  ]) sync* {
    if (_content == 0)
      throw ChatFailure(switch (reason) {
        ChatFinishReason.stop => ChatFailureKind.emptyResponse,
        ChatFinishReason.length => ChatFailureKind.length,
        ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
      });
    _done = true;
    _complete = true;
    yield ChatCompleted(reason);
  }
}

final class NativeChatJsonParser {
  const NativeChatJsonParser({
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
  });
  final int maxContentBytes, maxReasoningBytes;
  List<ChatGenerationEvent> parse(List<int> bytes, ModelProtocol protocol) {
    try {
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) throw const FormatException();
      if (data['error'] != null || data['type'] == 'error') {
        throw const ChatFailure(ChatFailureKind.request);
      }
      if (protocol == ModelProtocol.anthropicMessages) {
        final blocks = data['content'];
        if (blocks is! List) throw const FormatException();
        final content = StringBuffer(), thought = StringBuffer();
        for (final block in blocks) {
          if (block is Map &&
              block['type'] == 'text' &&
              block['text'] is String)
            content.write(block['text']);
          if (block is Map &&
              block['type'] == 'thinking' &&
              block['thinking'] is String)
            thought.write(block['thinking']);
        }
        return _events(
          content.toString(),
          thought.toString(),
          data['stop_reason'] == 'max_tokens'
              ? ChatFinishReason.length
              : ChatFinishReason.stop,
        );
      }
      final candidates = data['candidates'];
      if (candidates is! List || candidates.length != 1)
        throw const FormatException();
      final candidate = candidates.single;
      if (candidate is! Map) throw const FormatException();
      final parts = (candidate['content'] as Map?)?['parts'];
      if (parts is! List) throw const FormatException();
      final content = StringBuffer(), thought = StringBuffer();
      for (final part in parts) {
        if (part is Map && part['text'] is String)
          ((part['thought'] == true) ? thought : content).write(part['text']);
      }
      return _events(
        content.toString(),
        thought.toString(),
        candidate['finishReason'] == 'MAX_TOKENS'
            ? ChatFinishReason.length
            : ChatFinishReason.stop,
      );
    } on ChatFailure {
      rethrow;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.invalidResponse);
    }
  }

  List<ChatGenerationEvent> _events(
    String content,
    String thought,
    ChatFinishReason reason,
  ) {
    if (utf8.encode(content).length > maxContentBytes ||
        utf8.encode(thought).length > maxReasoningBytes)
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    if (content.isEmpty)
      throw ChatFailure(
        reason == ChatFinishReason.length
            ? ChatFailureKind.length
            : ChatFailureKind.emptyResponse,
      );
    return [
      if (thought.isNotEmpty) ChatReasoningDelta(thought),
      ChatTextDelta(content),
      ChatCompleted(reason),
    ];
  }
}
