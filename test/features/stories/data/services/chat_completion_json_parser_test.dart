// 验证非流式聊天补全 JSON 的严格结构、推理优先级、字节上限、事件顺序和脱敏失败分类。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_completion_json_parser.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';

void main() {
  test('reasoning precedes content and refusal in one validated completion', () {
    final events = const ChatCompletionJsonParser().parse(
      _body(
        message: {
          'role': 'assistant',
          'reasoning_content': '思考',
          'reasoning': 'ignored mirror',
          'content': '正文',
          'refusal': '拒绝',
        },
      ),
    );

    expect(_values(events), [
      ('reasoning', '思考'),
      '正文',
      '拒绝',
      ChatFinishReason.contentFilter,
    ]);
  });

  test('reasoning uses the first non-empty string and ignores other shapes', () {
    for (final entry in <Map<String, Object?>, String>{
      {'reasoning_content': '甲', 'reasoning': '乙'}: '甲',
      {'reasoning_content': '', 'reasoning': '乙'}: '乙',
      {'reasoning_content': null, 'reasoning': '乙'}: '乙',
      {'reasoning_content': <Object?>[], 'reasoning': '乙'}: '乙',
      {'reasoning': 42, 'content': '正文'}: '',
    }.entries) {
      final events = const ChatCompletionJsonParser().parse(
        _body(
          message: {
            ...entry.key,
            'content': '正文',
          },
        ),
      );
      expect(
        _values(events),
        [
          if (entry.value.isNotEmpty) ('reasoning', entry.value),
          '正文',
          ChatFinishReason.stop,
        ],
      );
    }
  });

  test('missing or null finish means stop and refusal changes stop to filter', () {
    for (final body in [
      _body(finishReason: null),
      _body(omitFinishReason: true),
      _body(message: {'content': '正文'}),
    ]) {
      expect(_values(const ChatCompletionJsonParser().parse(body)), [
        '正文',
        ChatFinishReason.stop,
      ]);
    }
    for (final entry in {
      'length': ChatFinishReason.length,
      'content_filter': ChatFinishReason.contentFilter,
    }.entries) {
      expect(
        _values(
          const ChatCompletionJsonParser().parse(
            _body(finishReason: entry.key),
          ),
        ),
        ['正文', entry.value],
      );
    }
    expect(
      _values(
        const ChatCompletionJsonParser().parse(
          _body(
            message: {'content': null, 'refusal': '不能帮助'},
            finishReason: 'stop',
          ),
        ),
      ),
      ['不能帮助', ChatFinishReason.contentFilter],
    );
    expect(
      _values(
        const ChatCompletionJsonParser().parse(
          _body(
            message: {'refusal': '拒绝'},
            finishReason: 'length',
          ),
        ),
      ),
      ['拒绝', ChatFinishReason.length],
    );
  });

  test('top-level provider errors use the existing request classification', () {
    expect(
      () => const ChatCompletionJsonParser().parse(
        _body(error: {'message': 'private response'}),
      ),
      throwsA(_failure(ChatFailureKind.request)),
    );
  });

  test('malformed roots, choices, messages and text types are invalid', () {
    final invalid = <List<int>>[
      utf8.encode('{private-not-json}'),
      utf8.encode('[]'),
      utf8.encode('{}'),
      _body(choicesValue: 'private'),
      _body(choices: const []),
      _body(choices: const [null]),
      _body(choices: const [
        {'message': 'private'},
      ]),
      _body(
        message: {
          'role': 'user',
          'content': 'private',
        },
      ),
      _body(
        message: {
          'content': <Object?>[],
        },
      ),
      _body(
        message: {
          'refusal': false,
        },
      ),
      _body(finishReasonValue: 12),
    ];
    for (final bytes in invalid) {
      expect(
        () => const ChatCompletionJsonParser().parse(bytes),
        throwsA(_failure(ChatFailureKind.invalidResponse)),
      );
    }
  });

  test('multiple choices, tool calls and unknown finish reasons are unsupported', () {
    final unsupported = <List<int>>[
      _body(
        choices: const [
          {
            'message': {'content': 'one'},
          },
          {
            'message': {'content': 'two'},
          },
        ],
      ),
      _body(
        message: {
          'content': 'private',
          'tool_calls': const [
            {'name': 'private-tool'},
          ],
        },
      ),
      _body(
        message: {
          'content': 'private',
          'function_call': const {'name': 'private-function'},
        },
      ),
      _body(finishReason: 'tool_calls'),
      _body(finishReason: 'unknown'),
    ];
    for (final bytes in unsupported) {
      expect(
        () => const ChatCompletionJsonParser().parse(bytes),
        throwsA(_failure(ChatFailureKind.unsupportedResponse)),
      );
    }
  });

  test('invalid UTF-8 and invalid later fields emit no earlier event', () {
    final invalidUtf8 = <int>[0xff, 10];
    expect(
      () => const ChatCompletionJsonParser().parse(invalidUtf8),
      throwsA(_failure(ChatFailureKind.invalidResponse)),
    );

    final received = <ChatGenerationEvent>[];
    expect(
      () => received.addAll(
        const ChatCompletionJsonParser().parse(
          _body(
            message: {
              'reasoning_content': 'must not escape',
              'content': <Object?>[],
            },
          ),
        ),
      ),
      throwsA(_failure(ChatFailureKind.invalidResponse)),
    );
    expect(received, isEmpty);
  });

  test('content and reasoning have independent UTF-8 byte caps', () {
    expect(
      _values(
        const ChatCompletionJsonParser(
          maxContentBytes: 6,
          maxReasoningBytes: 6,
        ).parse(
          _body(
            message: {
              'reasoning_content': '你好',
              'content': '正文',
            },
          ),
        ),
      ),
      [('reasoning', '你好'), '正文', ChatFinishReason.stop],
    );
    for (final bytes in [
      _body(
        message: {
          'content': '你',
          'refusal': '好',
        },
      ),
      _body(
        message: {
          'reasoning_content': '你好',
          'content': 'a',
        },
      ),
    ]) {
      expect(
        () => const ChatCompletionJsonParser(
          maxContentBytes: 5,
          maxReasoningBytes: 5,
        ).parse(bytes),
        throwsA(_failure(ChatFailureKind.responseTooLarge)),
      );
    }
  });
}

List<int> _body({
  Map<String, Object?> message = const {
    'role': 'assistant',
    'content': '正文',
  },
  String? finishReason = 'stop',
  Object? finishReasonValue,
  bool omitFinishReason = false,
  List<Object?>? choices,
  Object? choicesValue,
  Object? error,
}) => utf8.encode(
  jsonEncode({
    'error': ?error,
    'choices': choicesValue ??
        choices ??
        [
          {
            'message': message,
            if (!omitFinishReason)
              'finish_reason': finishReasonValue ?? finishReason,
          },
        ],
  }),
);

List<Object> _values(Iterable<ChatGenerationEvent> events) => events
    .map(
      (event) => switch (event) {
        ChatReasoningDelta(:final text) => ('reasoning', text),
        ChatTextDelta(:final text) => text,
        ChatCompleted(:final reason) => reason,
      },
    )
    .toList();

Matcher _failure(ChatFailureKind kind) => isA<ChatFailure>()
    .having((failure) => failure.kind, 'kind', kind)
    .having(
      (failure) => failure.toString(),
      'redacted diagnostic',
      'ChatFailure(${kind.name})',
    );
