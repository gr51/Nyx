// 验证原生 SSE 与 JSON 的字节分片、结束证据、推理隔离、限额和异常脱敏。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/data/services/native_chat_response_parser.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';

const _nativeProtocols = [ModelProtocol.anthropicMessages, ModelProtocol.geminiGenerateContent];
const _secret = 'synthetic-upstream-credential';

Matcher _failure(ChatFailureKind kind) => isA<ChatFailure>()
    .having((error) => error.kind, 'kind', kind)
    .having((error) => error.toString(), 'redacted', isNot(contains(_secret)));

String _event(Object value) => 'data: ${jsonEncode(value)}\r\n\r\n';

Map<String, Object?> _payload(ModelProtocol protocol, {
  String text = '答复🙂', String thought = '思考中', bool finish = true,
}) => protocol == ModelProtocol.anthropicMessages ? {
  'content': [
    {'type': 'thinking', 'thinking': thought},
    {'type': 'text', 'text': text},
  ],
  'stop_reason': finish ? 'end_turn' : null,
} : {
  'candidates': [{
    'content': {'role': 'model', 'parts': [
      {'text': thought, 'thought': true}, {'text': text},
    ]},
    if (finish) 'finishReason': 'STOP',
  }],
};

String _stream(ModelProtocol protocol) => protocol == ModelProtocol.anthropicMessages
    ? [
        _event({'type': 'message_start', 'message': {}}),
        _event({'type': 'content_block_start', 'content_block': {'type': 'thinking', 'thinking': '思'}}),
        _event({'type': 'content_block_delta', 'delta': {'type': 'thinking_delta', 'thinking': '考中'}}),
        _event({'type': 'content_block_delta', 'delta': {'type': 'signature_delta', 'signature': _secret}}),
        _event({'type': 'content_block_start', 'content_block': {'type': 'text', 'text': '答'}}),
        _event({'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': '复🙂'}}),
        _event({'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}}),
      ].join()
    : _event(_payload(protocol, finish: false)) + _event({'candidates': [{'finishReason': 'STOP'}]});

void main() {
  for (final protocol in _nativeProtocols) {
    test('$protocol SSE accepts every split offset, BOM, CRLF and UTF-8', () {
      final bytes = utf8.encode('\uFEFF: heartbeat\r\n\r\n${_stream(protocol)}');
      for (var split = 0; split <= bytes.length; split++) {
        final parser = NativeChatResponseParser(protocol);
        final events = [...parser.add(bytes.sublist(0, split)), ...parser.add(bytes.sublist(split)), ...parser.close()];
        expect(events.whereType<ChatTextDelta>().map((e) => e.text).join(), '答复🙂');
        expect(events.whereType<ChatReasoningDelta>().map((e) => e.text).join(), '思考中');
        expect(events.whereType<ChatCompleted>().single.reason, ChatFinishReason.stop);
      }
    });

    test('$protocol multiline data and comments form one event', () {
      final data = protocol == ModelProtocol.anthropicMessages
          ? {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'answer'}}
          : _payload(protocol);
      final source = 'data: {\ndata: ${jsonEncode(data).substring(1)}\n: comment\n\n';
      final parser = NativeChatResponseParser(protocol);
      expect(parser.add(utf8.encode(source)).whereType<ChatTextDelta>().single.text,
        protocol == ModelProtocol.anthropicMessages ? 'answer' : '答复🙂');
    });

    test('$protocol incomplete EOF and invalid UTF-8 remain typed and redacted', () {
      for (final bytes in [utf8.encode('data: {"private":"$_secret"'), [100, 97, 116, 97, 58, 32, 0xe4]]) {
        final parser = NativeChatResponseParser(protocol);
        expect(parser.add(bytes), isEmpty);
        expect(() => parser.close().toList(), throwsA(_failure(bytes.last == 0xe4
            ? ChatFailureKind.invalidResponse : ChatFailureKind.interrupted)));
      }
      final parser = NativeChatResponseParser(protocol);
      expect(() => parser.add([0xff, 10]).toList(), throwsA(_failure(ChatFailureKind.invalidResponse)));
      expect(parser.close(), isEmpty);
    });

    test('$protocol SSE event errors, JSON errors and malformed shapes redact diagnostics', () {
      for (final source in [
        'event: error\ndata: $_secret\n\n',
        'event: error\n\n',
        _event({'error': {'message': _secret}}),
      ]) {
        expect(() => NativeChatResponseParser(protocol).add(utf8.encode(source)).toList(),
          throwsA(_failure(ChatFailureKind.request)));
      }
      for (final value in [
        [_secret],
        protocol == ModelProtocol.anthropicMessages
          ? {'type': 'message_delta', 'delta': _secret}
          : {'candidates': [{'content': _secret}]},
      ]) {
        expect(() => NativeChatResponseParser(protocol).add(utf8.encode(_event(value))).toList(),
          throwsA(_failure(ChatFailureKind.invalidResponse)));
      }
      expect(() => NativeChatResponseParser(protocol).add(utf8.encode('data: $_secret\n\n')).toList(),
        throwsA(_failure(ChatFailureKind.invalidResponse)));
      expect(() => const NativeChatJsonParser().parse(utf8.encode(_secret), protocol),
        throwsA(_failure(ChatFailureKind.invalidResponse)));
    });

    test('$protocol total and unterminated event byte caps are enforced', () {
      expect(() => NativeChatResponseParser(protocol, maxResponseBytes: 3).add([1, 2, 3, 4]).toList(),
        throwsA(_failure(ChatFailureKind.responseTooLarge)));
      final parser = NativeChatResponseParser(protocol, maxEventBytes: 8);
      expect(parser.add(utf8.encode('data: 12')), isEmpty);
      expect(() => parser.add([51]).toList(), throwsA(_failure(ChatFailureKind.responseTooLarge)));
    });

    test('$protocol JSON separates thought and body and applies UTF-8 caps', () {
      final bytes = utf8.encode(jsonEncode(_payload(protocol)));
      final events = const NativeChatJsonParser(maxContentBytes: 10, maxReasoningBytes: 9).parse(bytes, protocol);
      expect(events.whereType<ChatTextDelta>().single.text, '答复🙂');
      expect(events.whereType<ChatReasoningDelta>().single.text, '思考中');
      for (final parser in [
        const NativeChatJsonParser(maxContentBytes: 9),
        const NativeChatJsonParser(maxReasoningBytes: 8),
      ]) {
        expect(() => parser.parse(bytes, protocol), throwsA(_failure(ChatFailureKind.responseTooLarge)));
      }
    });

    for (final reasoning in [false, true]) {
      test('$protocol accumulates UTF-8 ${reasoning ? 'reasoning' : 'body'} bytes across SSE events', () {
        Map<String, Object?> payload(String text) =>
            protocol == ModelProtocol.anthropicMessages
            ? {
                'type': 'content_block_delta',
                'delta': {
                  'type': reasoning ? 'thinking_delta' : 'text_delta',
                  reasoning ? 'thinking' : 'text': text,
                },
              }
            : _payload(protocol, text: reasoning ? '' : text,
                thought: reasoning ? text : '', finish: false);
        final parser = NativeChatResponseParser(protocol,
          maxContentBytes: 6, maxReasoningBytes: 6);
        final accepted = [
          ...parser.add(utf8.encode(_event(payload('思')))),
          ...parser.add(utf8.encode(_event(payload('考')))),
        ];
        expect(accepted, hasLength(2));
        expect(reasoning
          ? accepted.whereType<ChatReasoningDelta>().map((e) => e.text).join()
          : accepted.whereType<ChatTextDelta>().map((e) => e.text).join(), '思考');
        expect(() => parser.add(utf8.encode(_event(payload('a')))).toList(),
          throwsA(_failure(ChatFailureKind.responseTooLarge)));
        expect(parser.add(utf8.encode(_event(payload('late')))), isEmpty);
        expect(parser.close(), isEmpty);
      });
    }

    test('$protocol truncated and filtered JSON retain finish reasons even without body', () {
      for (final (wire, reason, failure) in [
        (protocol == ModelProtocol.anthropicMessages ? 'max_tokens' : 'MAX_TOKENS', ChatFinishReason.length, ChatFailureKind.length),
        (protocol == ModelProtocol.anthropicMessages ? 'refusal' : 'SAFETY', ChatFinishReason.contentFilter, ChatFailureKind.contentFilter),
      ]) {
        for (final empty in [false, true]) {
          final payload = _payload(protocol, text: empty ? '' : 'body');
          if (protocol == ModelProtocol.anthropicMessages) {
            payload['stop_reason'] = wire;
          } else {
            ((payload['candidates'] as List).single as Map)['finishReason'] = wire;
          }
          List<ChatGenerationEvent> parse() => const NativeChatJsonParser().parse(utf8.encode(jsonEncode(payload)), protocol);
          if (empty) {
            expect(parse, throwsA(_failure(failure)));
          } else {
            expect(parse().whereType<ChatCompleted>().single.reason, reason);
          }
        }
      }
    });
  }

  test('Anthropic ignores future lifecycle and citation metadata without completing early', () {
    final parser = NativeChatResponseParser(ModelProtocol.anthropicMessages);
    expect(parser.add(utf8.encode([
      _event({'type': 'future_metadata', 'private': _secret}),
      _event({'type': 'content_block_delta', 'delta': {
        'type': 'citations_delta', 'citation': {'source': _secret},
      }}),
    ].join())), isEmpty);
    final events = parser.add(utf8.encode(_stream(ModelProtocol.anthropicMessages))).toList();
    expect(events.whereType<ChatTextDelta>().map((e) => e.text).join(), '答复🙂');
    expect(events.whereType<ChatCompleted>(), hasLength(1));
  });

  test('Gemini validates both channels before emitting anything from an oversized event', () {
    final parser = NativeChatResponseParser(ModelProtocol.geminiGenerateContent, maxContentBytes: 1);
    final events = <ChatGenerationEvent>[];
    expect(() {
      for (final event in parser.add(utf8.encode(_event(_payload(ModelProtocol.geminiGenerateContent))))) {
        events.add(event);
      }
    }, throwsA(_failure(ChatFailureKind.responseTooLarge)));
    expect(events, isEmpty);
  });

  test('Gemini prompt blocking and finish-only filters are recognized in SSE and JSON', () {
    for (final payload in [
      {'promptFeedback': {'blockReason': 'SAFETY'}},
      {'candidates': [{'finishReason': 'RECITATION'}]},
    ]) {
      expect(() => NativeChatResponseParser(ModelProtocol.geminiGenerateContent)
        .add(utf8.encode(_event(payload))).toList(), throwsA(_failure(ChatFailureKind.contentFilter)));
      expect(() => const NativeChatJsonParser().parse(utf8.encode(jsonEncode(payload)), ModelProtocol.geminiGenerateContent),
        throwsA(_failure(ChatFailureKind.contentFilter)));
    }
  });

  test('tool output and unknown stop reasons never become a successful text answer', () {
    for (final (protocol, payload) in [
      (ModelProtocol.anthropicMessages, {'content': [{'type': 'text', 'text': 'visible'}, {'type': 'tool_use'}], 'stop_reason': 'tool_use'}),
      (ModelProtocol.geminiGenerateContent, {'candidates': [{'content': {'parts': [{'functionCall': {'name': _secret}}]}, 'finishReason': 'STOP'}]}),
      (ModelProtocol.geminiGenerateContent, {'candidates': [{'finishReason': 'unknown'}]}),
    ]) {
      expect(() => const NativeChatJsonParser().parse(utf8.encode(jsonEncode(payload)), protocol),
        throwsA(_failure(ChatFailureKind.unsupportedResponse)));
    }
  });
}
