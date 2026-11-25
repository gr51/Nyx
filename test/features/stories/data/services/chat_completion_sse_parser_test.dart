// 验证聊天 SSE 的推理与正文事件、字节边界、完成判断、错误类型和独立大小上限。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_completion_sse_parser.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';

void main() {
  test('reasoning precedes content and refusal with byte splits', () {
    final bytes = utf8.encode(_chunk(
      delta: {
        'reasoning_content': '思考',
        'content': '正文',
        'refusal': '拒绝',
      },
      finish: 'stop',
    ));
    for (var i = 0; i <= bytes.length; i++) {
      expect(_parse([bytes.sublist(0, i), bytes.sublist(i)]), [
        ('reasoning', '思考'),
        '正文',
        '拒绝',
        ChatFinishReason.contentFilter,
      ]);
    }
    expect(const ChatReasoningDelta('private').toString(), 'ChatReasoningDelta(<redacted>)');
  });

  test('a thought mirrored under both names is emitted once', () {
    for (final entry in <Map<String, Object?>, String>{
      {'reasoning_content': '思考', 'reasoning': '思考'}: '思考',
      {'reasoning_content': '甲', 'reasoning': '乙'}: '甲',
      {'reasoning_content': '', 'reasoning': '乙'}: '乙',
      {'reasoning_content': null, 'reasoning': '乙'}: '乙',
      {'reasoning_content': <Object?>[], 'reasoning': '乙'}: '乙',
      {'reasoning': '乙'}: '乙',
    }.entries) {
      expect(_parse([utf8.encode(_chunk(
        delta: {...entry.key, 'content': 'ok'}, finish: 'stop',
      ))]), [('reasoning', entry.value), 'ok', ChatFinishReason.stop]);
    }
  });

  test('empty, null and structured reasoning fields are ignored', () {
    for (final value in <Object?>[null, '', {}, [], 3, true]) {
      expect(_parse([utf8.encode(_chunk(
        delta: {'reasoning_content': value, 'reasoning': value, 'content': 'ok'},
        finish: 'stop',
      ))]), ['ok', ChatFinishReason.stop]);
    }
  });

  test('reasoning alone preserves empty, length and filter classifications', () {
    for (final entry in {
      'stop': ChatFailureKind.emptyResponse,
      'length': ChatFailureKind.length,
      'content_filter': ChatFailureKind.contentFilter,
    }.entries) {
      final parser = ChatCompletionSseParser();
      final received = <ChatGenerationEvent>[];
      expect(() {
        for (final event in parser.add(utf8.encode(_chunk(
          delta: {'reasoning_content': 'private'}, finish: entry.key,
        )))) {
          received.add(event);
        }
      }, throwsA(_failure(entry.value)));
      expect(_values(received), [('reasoning', 'private')]);
      expect(parser.isComplete, isFalse);
    }
    expect(
      () => _parse([utf8.encode('${_chunk(delta: {'reasoning': 'private'})}data: [DONE]\n\n')]),
      throwsA(_failure(ChatFailureKind.emptyResponse)),
    );
  });

  test('reasoning has its own UTF-8 cap and still counts toward response cap', () {
    final parser = ChatCompletionSseParser(maxContentBytes: 1, maxReasoningBytes: 6);
    expect(_values(parser.add(utf8.encode(_chunk(delta: {'reasoning_content': '你'})))), [
      ('reasoning', '你'),
    ]);
    expect(_values(parser.add(utf8.encode(_chunk(delta: {'reasoning': '好'})))), [
      ('reasoning', '好'),
    ]);
    expect(
      () => parser.add(utf8.encode(_chunk(delta: {'reasoning': 'a'}))).toList(),
      throwsA(_failure(ChatFailureKind.responseTooLarge)),
    );
    final bytes = utf8.encode(_chunk(
      delta: {'reasoning_content': '你好', 'content': 'x'}, finish: 'stop',
    ));
    expect(_parse([bytes], parser: ChatCompletionSseParser(
      maxContentBytes: 1, maxReasoningBytes: 6, maxResponseBytes: bytes.length,
    )), [('reasoning', '你好'), 'x', ChatFinishReason.stop]);
    expect(
      () => _parse([bytes], parser: ChatCompletionSseParser(maxResponseBytes: bytes.length - 1)),
      throwsA(_failure(ChatFailureKind.responseTooLarge)),
    );
  });

  test('whole-event validation precedes both reasoning and body emission', () {
    for (final delta in <Map<String, Object?>>[
      {'reasoning_content': 'ok', 'content': []},
      {'reasoning_content': 'over', 'content': 'x'},
      {'reasoning_content': '', 'reasoning': 'over', 'content': 'x'},
      {'reasoning': 'ok', 'content': 'over'},
    ]) {
      final parser = ChatCompletionSseParser(maxReasoningBytes: 2, maxContentBytes: 1);
      final received = <ChatGenerationEvent>[];
      expect(() {
        for (final event in parser.add(utf8.encode(_chunk(delta: delta)))) {
          received.add(event);
        }
      }, throwsA(_failure(delta['content'] is List
          ? ChatFailureKind.invalidResponse : ChatFailureKind.responseTooLarge)));
      expect(received, isEmpty);
    }
  });

  test('UTF-8, BOM and CRLF survive every possible network split', () {
    const text = '你好 café \u{10400}';
    final bytes = utf8.encode(
      '﻿: keepalive\r\n\r\n'
      'id: 42\r\nevent: message\r\n'
      'data: {"choices":[\r\n'
      'data: {"index":0,"delta":{"content":"$text"},\r\n'
      'data: "finish_reason":null}]}\r\n\r\n'
      'data: [DONE]\r\n\r\n',
    );
    for (var i = 0; i <= bytes.length; i++) {
      expect(_parse([bytes.sublist(0, i), bytes.sublist(i)]), [
        text,
        ChatFinishReason.stop,
      ], reason: 'split at byte $i');
    }
    expect(_parse(bytes.map((byte) => [byte])), [text, ChatFinishReason.stop]);
  });

  test('bare CR, LF, comments and unknown SSE fields are accepted', () {
    final source =
        ': keepalive\n\nretry: 1000\nid\nunknown: value\n\n'
        '${_chunk(text: 'one').replaceAll('\n', '\r')}'
        '${_chunk(text: 'two')}data: [DONE]\n\n';
    expect(_parse([utf8.encode(source)]), [
      'one',
      'two',
      ChatFinishReason.stop,
    ]);
  });

  test(
    'role-only, empty, usage and empty data events do not produce deltas',
    () {
      final source =
          '${_chunk(delta: {'role': 'assistant', 'content': ''})}'
          '${_chunk(delta: {'content': null})}'
          '${_chunk()}'
          '${_event({
            'choices': [],
            'usage': {'total_tokens': 2},
          })}'
          'data:\n\ndata:  \n\n'
          '${_chunk(text: 'answer')}'
          '${_chunk(finish: 'stop')}';
      expect(_parse([utf8.encode(source)]), ['answer', ChatFinishReason.stop]);
    },
  );

  for (final entry in {
    'stop': ChatFinishReason.stop,
    'length': ChatFinishReason.length,
    'content_filter': ChatFinishReason.contentFilter,
  }.entries) {
    test('partial text with ${entry.key} is completed, not a failure', () {
      final parser = ChatCompletionSseParser();
      final events = parser.add(
        utf8.encode(_chunk(text: 'partial', finish: entry.key)),
      );
      expect(_values(events), ['partial', entry.value]);
      expect(parser.isComplete, isTrue);
      expect(parser.close(), isEmpty);
      expect(parser.add(utf8.encode('data: [DONE]\n\n')), isEmpty);
    });
  }

  test('a finish-only event without delta is completion evidence', () {
    expect(
      _parse([
        utf8.encode(_chunk(text: 'answer')),
        utf8.encode(
          _event({
            'choices': [
              {'finish_reason': 'stop'},
            ],
          }),
        ),
      ]),
      ['answer', ChatFinishReason.stop],
    );
  });

  test(
    '[DONE] completes without finish_reason and ignores subsequent data',
    () {
      expect(
        _parse([
          utf8.encode('${_chunk(text: 'answer')}data: [DONE]\n\nmalformed\n\n'),
        ]),
        ['answer', ChatFinishReason.stop],
      );
    },
  );

  test('refusal text is emitted and completes as a filtered result', () {
    expect(
      _parse([
        utf8.encode(
          '${_chunk(refusal: 'Cannot help.')}${_chunk(finish: 'stop')}',
        ),
      ]),
      ['Cannot help.', ChatFinishReason.contentFilter],
    );
    expect(
      _parse([
        utf8.encode(
          '${_chunk(text: 'Partial. ', refusal: 'Refused.')}data: [DONE]\n\n',
        ),
      ]),
      ['Partial. ', 'Refused.', ChatFinishReason.contentFilter],
    );
  });

  test('empty terminal responses have redacted typed reasons', () {
    for (final entry in {
      'stop': ChatFailureKind.emptyResponse,
      'length': ChatFailureKind.length,
      'content_filter': ChatFailureKind.contentFilter,
    }.entries) {
      expect(
        () => _parse([utf8.encode(_chunk(finish: entry.key))]),
        throwsA(_failure(entry.value)),
      );
    }
    expect(
      () => _parse([utf8.encode('data: [DONE]\n\n')]),
      throwsA(_failure(ChatFailureKind.emptyResponse)),
    );
  });

  test('EOF without a complete terminal SSE event is interrupted', () {
    for (final source in [
      '',
      ': heartbeat\n\n',
      _chunk(delta: {'role': 'assistant'}),
      _chunk(text: 'partial'),
      '${_chunk(text: 'partial')}data: [DONE]',
      '${_chunk(text: 'partial')}data: [DONE]\n',
      '${_chunk(text: 'partial')}data: {"choices":',
      '${_chunk(text: 'partial')}${_chunk(finish: 'stop').trimRight()}\n',
    ]) {
      expect(
        () => _parse([utf8.encode(source)]),
        throwsA(_failure(ChatFailureKind.interrupted)),
      );
    }
  });

  test(
    'malformed and truncated UTF-8 is rejected without decoder diagnostics',
    () {
      for (final chunks in <List<List<int>>>[
        [
          [0xff, 10],
        ],
        [
          [0xe4],
          [0xbd, 10],
        ],
        [
          [0xe4],
          [0xbd],
        ],
        [
          utf8.encode('data: '),
          [0xc0, 0xaf, 10, 10],
        ],
      ]) {
        expect(
          () => _parse(chunks),
          throwsA(_failure(ChatFailureKind.invalidResponse)),
        );
      }
    },
  );

  test(
    'malformed JSON, choices and text shapes only expose typed failures',
    () {
      final sources = [
        'data: {secret-response-not-json}\n\n',
        _event(null),
        _event([]),
        _event({}),
        _event({'choices': {}}),
        _event({
          'choices': [null],
        }),
        _event({
          'choices': [
            {'delta': 'secret-response'},
          ],
        }),
        _event({
          'choices': [
            {'delta': {}, 'finish_reason': 12},
          ],
        }),
        _chunk(
          delta: {
            'content': ['secret-response'],
          },
        ),
        _chunk(delta: {'refusal': false}),
        _chunk(delta: {'role': 'user'}),
      ];
      for (final source in sources) {
        expect(
          () => _parse([utf8.encode(source)]),
          throwsA(_failure(ChatFailureKind.invalidResponse)),
        );
      }
    },
  );

  test(
    'provider errors and error events do not forward server diagnostics',
    () {
      for (final source in [
        _event({
          'error': {'message': 'secret-response'},
        }),
        'event: error\ndata: secret-response\n\n',
        'event: error\n\n',
      ]) {
        expect(
          () => _parse([utf8.encode(source)]),
          throwsA(_failure(ChatFailureKind.request)),
        );
      }
    },
  );

  test(
    'tool calls, legacy function calls and non-text choices are unsupported',
    () {
      for (final source in [
        _chunk(
          delta: {
            'tool_calls': [
              {'name': 'private-tool'},
            ],
          },
        ),
        _chunk(delta: {'tool_calls': []}),
        _chunk(
          delta: {
            'function_call': {'name': 'private-tool'},
          },
        ),
        _chunk(finish: 'tool_calls'),
        _chunk(finish: 'function_call'),
        _chunk(finish: 'unknown'),
        _event({
          'choices': [
            {'index': 1, 'delta': {}},
          ],
        }),
        _event({
          'choices': [
            {
              'message': {'content': 'non-streaming'},
            },
          ],
        }),
        _event({
          'choices': [
            {'delta': {}},
            {'delta': {}},
          ],
        }),
      ]) {
        expect(
          () => _parse([utf8.encode(source)]),
          throwsA(_failure(ChatFailureKind.unsupportedResponse)),
        );
      }
    },
  );

  test('an invalid event never exposes its otherwise valid text', () {
    final parser = ChatCompletionSseParser();
    final received = <ChatGenerationEvent>[];
    expect(() {
      for (final event in parser.add(
        utf8.encode(_chunk(text: 'must not emit', finish: 'tool_calls')),
      )) {
        received.add(event);
      }
    }, throwsA(_failure(ChatFailureKind.unsupportedResponse)));
    expect(received, isEmpty);
  });

  test(
    'response limit counts all network bytes, including ignored heartbeats',
    () {
      final bytes = utf8.encode('${_chunk(text: 'ok')}data: [DONE]\n\n');
      expect(
        _parse([
          bytes,
        ], parser: ChatCompletionSseParser(maxResponseBytes: bytes.length)),
        ['ok', ChatFinishReason.stop],
      );
      expect(
        () => _parse([
          bytes,
        ], parser: ChatCompletionSseParser(maxResponseBytes: bytes.length - 1)),
        throwsA(_failure(ChatFailureKind.responseTooLarge)),
      );
      final parser = ChatCompletionSseParser(maxResponseBytes: 8);
      expect(parser.add(utf8.encode(': h\n\n')), isEmpty);
      expect(
        () => parser.add(utf8.encode(': h\n\n')).toList(),
        throwsA(_failure(ChatFailureKind.responseTooLarge)),
      );
    },
  );

  test(
    'event limit rejects huge unframed lines and cumulative multiline data',
    () {
      for (final source in [
        List.filled(65, 'x').join(),
        ':${List.filled(64, 'x').join()}',
        List.filled(12, 'data: \n').join(),
        List.filled(12, 'id: a\n').join(),
      ]) {
        final parser = ChatCompletionSseParser(maxEventBytes: 64);
        expect(
          () => parser.add(utf8.encode(source)).toList(),
          throwsA(_failure(ChatFailureKind.responseTooLarge)),
        );
      }
    },
  );

  test('event limit resets after each event, not each network chunk', () {
    final text = _chunk(text: 'a');
    expect(
      _parse([
        utf8.encode('$text$text${_chunk(finish: 'stop')}'),
      ], parser: ChatCompletionSseParser(maxEventBytes: text.length + 10)),
      ['a', 'a', ChatFinishReason.stop],
    );
    final parser = ChatCompletionSseParser(maxEventBytes: 10);
    expect(parser.add(utf8.encode('data: ')), isEmpty);
    expect(
      () => parser.add(utf8.encode('12345')).toList(),
      throwsA(_failure(ChatFailureKind.responseTooLarge)),
    );
  });

  test(
    'content limit counts UTF-8 bytes across content and refusal deltas',
    () {
      final parser = ChatCompletionSseParser(maxContentBytes: 6);
      expect(_values(parser.add(utf8.encode(_chunk(text: '你')))), ['你']);
      expect(_values(parser.add(utf8.encode(_chunk(refusal: '好')))), ['好']);
      expect(
        () => parser.add(utf8.encode(_chunk(text: 'a'))).toList(),
        throwsA(_failure(ChatFailureKind.responseTooLarge)),
      );
      expect(
        _parse([
          utf8.encode(_chunk(text: '你好', finish: 'stop')),
        ], parser: ChatCompletionSseParser(maxContentBytes: 6)),
        ['你好', ChatFinishReason.stop],
      );
      expect(
        () => _parse([
          utf8.encode(_chunk(text: '你', refusal: '好')),
        ], parser: ChatCompletionSseParser(maxContentBytes: 5)),
        throwsA(_failure(ChatFailureKind.responseTooLarge)),
      );
    },
  );
}

List<Object> _parse(
  Iterable<List<int>> chunks, {
  ChatCompletionSseParser? parser,
}) {
  parser ??= ChatCompletionSseParser();
  final events = <ChatGenerationEvent>[];
  for (final chunk in chunks) {
    events.addAll(parser.add(chunk));
  }
  events.addAll(parser.close());
  return _values(events);
}

List<Object> _values(Iterable<ChatGenerationEvent> events) => events
    .map(
      (event) => switch (event) {
        ChatReasoningDelta(:final text) => ('reasoning', text),
        ChatTextDelta(:final text) => text,
        ChatCompleted(:final reason) => reason,
      },
    )
    .toList();

String _event(Object? data) => 'data: ${jsonEncode(data)}\n\n';

String _chunk({
  String? text,
  String? refusal,
  String? finish,
  Map<String, Object?>? delta,
}) => _event({
  'choices': [
    {
      'index': 0,
      'delta': delta ?? {'content': ?text, 'refusal': ?refusal},
      'finish_reason': finish,
    },
  ],
});

Matcher _failure(ChatFailureKind kind) => isA<ChatFailure>()
    .having((failure) => failure.kind, 'kind', kind)
    .having(
      (failure) => failure.toString(),
      'redacted diagnostic',
      'ChatFailure(${kind.name})',
    );
