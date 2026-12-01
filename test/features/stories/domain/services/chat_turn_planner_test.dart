// 验证一次发送的规划：用户消息先按规则改写再保存，世界书读保存后的对话，仅发送的规则只改请求副本，回复改写不丢正文。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/stories/domain/services/chat_resource_compiler.dart';
import 'package:nyx/features/stories/domain/services/chat_turn_planner.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

import '../../../../support/inline_regex_matcher.dart';

RegexRule _rule(
  String id,
  String pattern,
  String replacement, {
  List<RegexPlacement> placements = const [RegexPlacement.userInput],
  RegexScope scope = RegexScope.message,
  int? minDepth,
  int? maxDepth,
}) => RegexRule(
  id: id,
  name: id,
  revision: 1,
  pattern: pattern,
  replacement: replacement,
  placements: placements,
  scope: scope,
  minDepth: minDepth,
  maxDepth: maxDepth,
);

ChatMessage _user(String text) =>
    ChatMessage(role: ChatMessageRole.user, content: text);
ChatMessage _assistant(String text) =>
    ChatMessage(role: ChatMessageRole.assistant, content: text);
List<String> _contents(List<ChatMessage> messages) => [
  for (final message in messages) message.content,
];

Matcher _throwsKind(ChatResourceCompileFailureKind kind, [String? ruleId]) =>
    throwsA(
      isA<ChatResourceCompileException>()
          .having((error) => error.kind, 'kind', kind)
          .having((error) => error.resourceId, 'resourceId', ruleId),
    );

void main() {
  late InlineRegexMatcher matcher;
  late ChatTurnPlanner planner;
  setUp(() {
    matcher = InlineRegexMatcher();
    planner = ChatTurnPlanner(matcher);
  });

  Future<ChatTurnPlan> plan(
    List<RegexRule> rules,
    List<ChatMessage> messages, {
    List<Worldbook> books = const [],
    bool retry = false,
    MacroContext? macros,
  }) async {
    final catalog = ResourceCatalogSnapshot(
      revision: 1,
      regexRules: rules,
      worldbooks: books,
    );
    final selection = ChatResourceSelection(
      regexRuleIds: [for (final rule in rules) rule.id],
      worldbookIds: [for (final book in books) book.id],
    );
    return planner.plan(
      catalog: catalog,
      selection: selection,
      messages: messages,
      retryPins: retry
          ? (await planner.plan(
              catalog: catalog,
              selection: selection,
              messages: messages,
            )).pins
          : null,
      macros: macros,
    );
  }

  test(
    'a rule for the message rewrites what is kept and what is sent',
    () async {
      final messages = [_user('旧的 cat'), _assistant('cat'), _user('a cat')];
      final result = await plan([_rule('kept', '/cat/g', 'dog')], messages);

      expect(result.userText, 'a dog');
      // Earlier turns were rewritten, or not, when they were sent.
      expect(_contents(result.messages), ['旧的 cat', 'cat', 'a dog']);
      expect(result.rules.map((rule) => rule.id), ['kept']);
      expect(result.pins.single.id, 'kept');
      expect(_contents(messages), ['旧的 cat', 'cat', 'a cat']);
    },
  );

  test('a retry leaves the kept message as it is', () async {
    final result = await plan(
      [_rule('kept', '/cat/g', 'dog')],
      [_user('a cat')],
      retry: true,
    );
    expect(result.userText, 'a cat');
    expect(_contents(result.messages), ['a cat']);
  });

  test('fresh resources can skip rewriting an already saved user message', () async {
    final result = await planner.plan(
      catalog: ResourceCatalogSnapshot(revision: 2, regexRules: [
        _rule('kept', '/cat/g', 'dog'),
        _rule('request', '/cat/g', 'bird', scope: RegexScope.prompt),
      ]),
      selection: ChatResourceSelection(regexRuleIds: ['kept', 'request']),
      messages: [_user('a cat')],
      rewriteUserMessage: false,
    );
    expect(result.userText, 'a cat');
    expect(result.messages.last.content, 'a bird');
    expect(result.pins.map((pin) => pin.id), ['kept', 'request']);
  });

  test('a message rewritten to nothing is kept as written', () async {
    final result = await plan([_rule('wipe', '/.+/s', ' ')], [_user('你好')]);
    expect(result.userText, '你好');
    expect(_contents(result.messages), ['你好']);
  });

  test(
    'rules for the request touch only the copies, by role and depth',
    () async {
      final messages = [
        _user('x 3'),
        _assistant('x 2'),
        _user('x 1'),
        _assistant('x 0b'),
        _user('x 0'),
      ];
      final result = await plan([
        _rule('users', '/x/', 'u', scope: RegexScope.prompt, maxDepth: 2),
        _rule(
          'replies',
          '/x/',
          'r',
          scope: RegexScope.displayAndPrompt,
          placements: [RegexPlacement.aiOutput],
          minDepth: 2,
        ),
        // Shown only: the request never sees it.
        _rule(
          'shown',
          '/x/',
          'd',
          scope: RegexScope.display,
          placements: RegexPlacement.values,
        ),
      ], messages);

      expect(_contents(result.messages), ['x 3', 'r 2', 'u 1', 'x 0b', 'u 0']);
      expect(result.messages.map((message) => message.role), [
        for (final message in messages) message.role,
      ]);
      expect(result.userText, 'x 0');
    },
  );

  test('worldbooks read the conversation as kept; their text is rewritten '
      'only on its way out', () async {
    final book = Worldbook(
      id: 'book',
      name: '书',
      revision: 1,
      entries: [
        WorldbookEntry(id: 'kept', keys: const ['dog'], content: '狗的设定 secret'),
        WorldbookEntry(id: 'sent', keys: const ['pier'], content: '不该命中'),
        WorldbookEntry(
          id: 'deep',
          keys: const ['dog'],
          content: 'secret',
          position: WorldbookPosition.atDepth,
          depth: 1,
          role: PromptRole.user,
        ),
        WorldbookEntry(
          id: 'after',
          keys: const ['dog'],
          content: '留下 secret',
          position: WorldbookPosition.afterCharacter,
        ),
      ],
    );
    final result = await plan(
      [
        _rule('kept', '/cat/g', 'dog'),
        // Never seen by the worldbooks: it only changes what is sent.
        _rule('sent', '/dog/g', 'pier', scope: RegexScope.prompt),
        _rule(
          'lore',
          '/ ?secret/g',
          '',
          placements: [RegexPlacement.worldInfo],
        ),
      ],
      [_user('a cat')],
      books: [book],
    );

    expect(result.userText, 'a dog');
    expect(_contents(result.messages), ['a pier']);
    expect(result.lore.before, ['狗的设定']);
    expect(result.lore.after, ['留下']);
    // Text a rule leaves empty is not sent at all.
    expect(result.lore.atDepth, isEmpty);
  });

  test('macros reach the rules', () async {
    final result = await plan(
      [_rule('name', '/我/g', '{{user}}')],
      [_user('我来了')],
      macros: MacroContext(charName: '青禾', userName: '旅人'),
    );
    expect(result.userText, '旅人来了');
  });

  test('a rule that cannot run fails the turn and names itself', () async {
    final messages = [_user('a cat')];
    await expectLater(
      plan([
        _rule('fine', '/cat/', 'dog'),
        _rule('broken', '/(/', '', scope: RegexScope.prompt),
      ], messages),
      _throwsKind(ChatResourceCompileFailureKind.invalid, 'broken'),
    );
    matcher.failure = RegexFailureKind.timeout;
    await expectLater(
      plan([_rule('slow', '/cat/', 'dog')], messages),
      _throwsKind(ChatResourceCompileFailureKind.limit, 'slow'),
    );
    expect(_contents(messages), ['a cat']);
  });

  test(
    'without a matcher a turn with rules fails rather than go out as is',
    () async {
      const none = ChatTurnPlanner(null);
      final rule = _rule('kept', '/cat/', 'dog');
      final catalog = ResourceCatalogSnapshot(revision: 1, regexRules: [rule]);
      await expectLater(
        none.plan(
          catalog: catalog,
          selection: ChatResourceSelection(regexRuleIds: ['kept']),
          messages: [_user('a cat')],
        ),
        _throwsKind(ChatResourceCompileFailureKind.limit, 'kept'),
      );
      // No rule to run needs no matcher.
      final plain = await none.plan(
        catalog: catalog,
        selection: const ChatResourceSelection.empty(),
        messages: [_user('a cat')],
      );
      expect(plain.userText, 'a cat');
      expect(plain.rules, isEmpty);
    },
  );

  group('a reply', () {
    final rules = [
      _rule(
        'think',
        '/<think>.*?</think>/gs',
        '',
        placements: [RegexPlacement.aiOutput],
      ),
      // Rules for the user's text and for display leave it alone.
      _rule('user', '/答/g', '问'),
      _rule(
        'shown',
        '/答/g',
        '显',
        scope: RegexScope.display,
        placements: [RegexPlacement.aiOutput],
      ),
    ];

    test('is kept the way its rules rewrite it', () async {
      expect(await planner.reply('<think>想</think>答', rules), '答');
    });

    test('is never lost to a rule', () async {
      expect(
        await planner.reply('<think>全是思考</think>', rules),
        '<think>全是思考</think>',
      );
      matcher.failure = RegexFailureKind.timeout;
      // 规则无法完成时不再静默返回原文：由生成 owner 记录资源失败并保留已接收正文。
      await expectLater(
        planner.reply('<think>想</think>答', rules),
        throwsA(
          isA<ChatFailure>()
              .having((failure) => failure.kind, 'kind',
                  ChatFailureKind.resourceProcessing)
              .having((failure) => failure.phase, 'phase',
                  ChatFailurePhase.responseAccepted),
        ),
      );
      // 没有可安全匹配的 matcher 时，需要规则改写的回合同样判为资源失败，而不是原样发出。
      await expectLater(
        const ChatTurnPlanner(null).reply('<think>想</think>答', rules),
        throwsA(isA<ChatFailure>().having((failure) => failure.kind, 'kind',
            ChatFailureKind.resourceProcessing)),
      );
    });
  });
}
