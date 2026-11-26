// 覆盖有序提示、覆盖内容、稳定深度注入及 UTF-8 总预算边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';

const _history = [
  ChatMessage(role: ChatMessageRole.assistant, content: 'previous'),
  ChatMessage(role: ChatMessageRole.user, content: 'question'),
];
const _planner = ChatGenerationPromptPlanner();

void main() {
  test('trusted history has independent count and byte budgets alongside external blocks', () {
    final history = [
      ...List.filled(257, _history.last),
      ChatMessage(role: ChatMessageRole.assistant, content: 'h' * (600 * 1024)),
    ];
    final messages = _planner.assemble(
      messages: history,
      trustedHistory: true,
      request: ChatGenerationRequest(orderedPrompts: const [
        ChatOrderedPrompt(id: 'main', role: ChatMessageRole.system, content: 'external'),
        ChatOrderedPrompt.history(),
      ], injects: const [
        ChatPromptInjection(id: 'tail', role: ChatMessageRole.user, content: 'injection'),
      ]),
    );
    expect(messages, hasLength(history.length + 2));
    expect(messages.first.content, 'external');
    expect(messages.skip(1).take(history.length), history);
    expect(messages.last.content, 'injection');
  });

  test('trusted mode preserves external single, aggregate, override and injection limits', () {
    final tooLarge = isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    );
    final block = 'a' * ChatGenerationPromptPlanner.maxPromptBytes;
    for (final request in [
      ChatGenerationRequest(orderedPrompts: [
        ChatOrderedPrompt(id: 'utf8', role: ChatMessageRole.user, content: '界' * 90000),
      ]),
      ChatGenerationRequest(orderedPrompts: [
        for (var i = 0; i < 3; i++)
          ChatOrderedPrompt(id: 'block-$i', role: ChatMessageRole.user, content: block),
      ]),
      ChatGenerationRequest(orderedPrompts: const [
        ChatOrderedPrompt(id: 'override', role: ChatMessageRole.user, content: ''),
      ], overrides: {'override': '$block!'}),
      ChatGenerationRequest(injects: [
        ChatPromptInjection(id: 'big', role: ChatMessageRole.system, content: '$block!'),
      ]),
      ChatGenerationRequest(orderedPrompts: [
        ChatOrderedPrompt(id: 'block', role: ChatMessageRole.user, content: block),
      ], overrides: {'block': block}, injects: const [
        ChatPromptInjection(id: 'extra', role: ChatMessageRole.user, content: 'x'),
      ]),
      ChatGenerationRequest(orderedPrompts: [
        for (var i = 0; i < 256; i++)
          ChatOrderedPrompt(id: 'block-$i', role: ChatMessageRole.user, content: ''),
      ], injects: const [
        ChatPromptInjection(id: 'extra', role: ChatMessageRole.user, content: ''),
      ]),
    ]) {
      expect(() => _planner.assemble(
        messages: _history, request: request, trustedHistory: true,
      ), throwsA(tooLarge));
    }
    expect(() => _planner.assemble(
      messages: _history, request: ChatGenerationRequest(), trustedHistory: true,
      registered: [for (var i = 0; i < 257; i++)
        ChatPromptInjection(id: 'injection-$i', role: ChatMessageRole.user, content: ''),
      ],
    ), throwsA(tooLarge));
    expect(() => ChatGenerationRequest(injects: [for (var i = 0; i < 257; i++)
      ChatPromptInjection(id: 'injection-$i', role: ChatMessageRole.user, content: ''),
    ]), throwsA(tooLarge));
  });

  test('trusted history and final assembled request still have explicit hard limits', () {
    final tooLarge = isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    );
    final full = 'h' * ChatGenerationPromptPlanner.maxAssembledBytes;
    for (final history in [
      [ChatMessage(role: ChatMessageRole.user, content: '$full!')],
      [ChatMessage(role: ChatMessageRole.user, content: '界' * (400 * 1024))],
      List.filled(ChatGenerationPromptPlanner.maxAssembledMessages + 1, _history.last),
    ]) {
      expect(() => _planner.assemble(
        messages: history, request: ChatGenerationRequest(), trustedHistory: true,
      ), throwsA(tooLarge));
    }
    expect(() => _planner.assemble(
      messages: [ChatMessage(role: ChatMessageRole.user, content: full)],
      request: ChatGenerationRequest(injects: const [
        ChatPromptInjection(id: 'extra', role: ChatMessageRole.user, content: 'x'),
      ]),
      trustedHistory: true,
    ), throwsA(tooLarge));
  });

  test('raw prompts never inspect unused historical count or bytes', () {
    final history = List.filled(
      ChatGenerationPromptPlanner.maxAssembledMessages + 1,
      ChatMessage(role: ChatMessageRole.user,
          content: 'h' * (ChatGenerationPromptPlanner.maxAssembledBytes + 1)),
    );
    for (final trustedHistory in [false, true]) {
      final messages = _planner.assemble(
        messages: history,
        trustedHistory: trustedHistory,
        request: ChatGenerationRequest(orderedPrompts: const [
          ChatOrderedPrompt(id: 'raw', role: ChatMessageRole.user, content: 'raw'),
        ]),
      );
      expect(messages.map((message) => message.content), ['raw']);
    }
  });

  test('ordered prompts keep role/order and override only the named block', () {
    final messages = _planner.assemble(
      messages: _history,
      request: ChatGenerationRequest(
        orderedPrompts: const [
          ChatOrderedPrompt(id: 'main', role: ChatMessageRole.system, content: 'old'),
          ChatOrderedPrompt.history(),
          ChatOrderedPrompt(id: 'tail', role: ChatMessageRole.user, content: 'last'),
        ],
        overrides: const {'main': 'new'},
        injects: const [
          ChatPromptInjection(id: 'a', role: ChatMessageRole.system, content: 'depth-a', depth: 1),
          ChatPromptInjection(id: 'b', role: ChatMessageRole.user, content: 'depth-b', depth: 1),
          ChatPromptInjection(id: 'first', role: ChatMessageRole.system, content: 'first', position: ChatInjectionPosition.before),
          ChatPromptInjection(id: 'last', role: ChatMessageRole.assistant, content: 'end', position: ChatInjectionPosition.after),
        ],
      ),
    );
    expect(messages.map((message) => message.content), [
      'first', 'new', 'previous', 'question', 'depth-a', 'depth-b', 'last', 'end',
    ]);
    expect(messages[5].role, ChatMessageRole.user);
    expect(_history.last.content, 'question');
  });

  test('raw request excludes history and excessive valid depth clamps to head', () {
    final messages = _planner.assemble(
      messages: _history,
      request: ChatGenerationRequest(
        orderedPrompts: const [
          ChatOrderedPrompt(id: 'raw', role: ChatMessageRole.user, content: 'raw'),
        ],
        injects: const [
          ChatPromptInjection(id: 'deep', role: ChatMessageRole.system, content: 'head', depth: 10000),
        ],
      ),
    );
    expect(messages.map((message) => message.content), ['head', 'raw']);
  });

  test('duplicate markers, ids, unknown overrides and invalid depths fail', () {
    for (final request in [
      ChatGenerationRequest(orderedPrompts: const [ChatOrderedPrompt.history(), ChatOrderedPrompt.history(id: 'other')]),
      ChatGenerationRequest(orderedPrompts: const [ChatOrderedPrompt.history(), ChatOrderedPrompt.history()]),
      ChatGenerationRequest(overrides: const {'missing': 'value'}),
      ChatGenerationRequest(injects: const [ChatPromptInjection(id: 'bad', role: ChatMessageRole.user, content: 'x', depth: -1)]),
    ]) {
      expect(() => _planner.assemble(messages: _history, request: request), throwsA(isA<ChatFailure>()));
    }
  });

  test('UTF-8 content limit uses bytes and never leaks offending content', () {
    final text = List.filled(90000, '界').join();
    expect(text.length, lessThan(ChatGenerationPromptPlanner.maxPromptBytes));
    expect(
      () => _planner.assemble(messages: [ChatMessage(role: ChatMessageRole.user, content: text)], request: ChatGenerationRequest()),
      throwsA(isA<ChatFailure>().having((failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge)),
    );
  });

  test('aggregate bytes and expanded message count have hard limits', () {
    final text = List.filled(ChatGenerationPromptPlanner.maxPromptBytes, 'a').join();
    expect(() => _planner.assemble(
      messages: [for (var i = 0; i < 3; i++) ChatMessage(role: ChatMessageRole.user, content: text)],
      request: ChatGenerationRequest(),
    ), throwsA(isA<ChatFailure>().having((failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge)));
    expect(() => _planner.assemble(
      messages: List.filled(256, _history.last),
      request: ChatGenerationRequest(injects: const [ChatPromptInjection(id: 'one', role: ChatMessageRole.user, content: 'x')]),
    ), throwsA(isA<ChatFailure>()));
  });
}
