// 验证对话的显示改写：只用会话选用且管显示的规则，按文本与深度生效，生成中的回复照保存后的样子显示，规则改动即时生效，失败的规则被跳过。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

RegexRule _rule(
  String id,
  String pattern,
  String replacement, {
  List<RegexPlacement> placements = const [RegexPlacement.aiOutput],
  RegexScope scope = RegexScope.display,
  bool enabled = true,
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
  enabled: enabled,
  minDepth: minDepth,
  maxDepth: maxDepth,
);

const _session = 's';
final _opening = ChatDisplayText.openingKey(_session);
String _user(String turn) => ChatDisplayText.userKey(_session, turn);
String _reply(String turn) => ChatDisplayText.replyKey(_session, turn);

ChatTurn _turn(
  String id,
  String user,
  String reply, {
  ChatTurnStatus status = ChatTurnStatus.complete,
}) => ChatTurn(id: id, userText: user, assistantText: reply, status: status);

Future<void> _tick() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late MemoryResourceCatalogRepository resources;
  late InlineRegexMatcher matcher;
  late ChatDisplayText display;
  late int notified;
  var macroReads = 0;

  void open(List<RegexRule> rules) {
    resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(revision: 1, regexRules: rules),
    );
    matcher = InlineRegexMatcher();
    display = ChatDisplayText(resources: resources, matcher: matcher);
    notified = 0;
    macroReads = 0;
    display.addListener(() => notified++);
    addTearDown(display.dispose);
  }

  Future<void> show(
    List<ChatTurn> turns, {
    List<String> ruleIds = const [],
    String opening = '开场 cat',
  }) async {
    display.show(
      chatDisplayLines(sessionId: _session, opening: opening, turns: turns),
      ruleIds: ruleIds,
      macros: () {
        macroReads++;
        return MacroContext(charName: '青禾', userName: '旅人');
      },
    );
    await _tick();
  }

  test('the conversation is listed from the oldest message on', () {
    final lines = chatDisplayLines(
      sessionId: _session,
      opening: '开场',
      turns: [
        _turn('a', '问', '答'),
        _turn('b', '再问', '写到一半', status: ChatTurnStatus.generating),
      ],
    );
    expect(lines.map((line) => line.key), [
      _opening,
      _user('a'),
      _reply('a'),
      _user('b'),
      _reply('b'),
    ]);
    expect(lines.map((line) => line.isUser), [false, true, false, true, false]);
    expect(lines.map((line) => line.settled), [true, true, true, true, false]);
    // A conversation without an opening has no line for it.
    expect(
      chatDisplayLines(sessionId: _session, opening: ' ', turns: const []),
      isEmpty,
    );
  });

  test('without rules chosen nothing is read and text shows as kept', () async {
    open([_rule('shown', '/cat/g', 'dog')]);
    await show([_turn('a', 'cat', 'cat')]);

    expect(display.of(_reply('a'), 'cat'), 'cat');
    expect(resources.loads, 0);
    expect(macroReads, 0);
    expect(matcher.asked, isEmpty);
    expect(notified, 0);
  });

  test(
    'only the chosen rules that have a say in what is shown are applied',
    () async {
      open([
        _rule('shown', '/cat/g', 'dog'),
        _rule(
          'users',
          '/cat/g',
          '{{user}}',
          placements: [RegexPlacement.userInput],
          scope: RegexScope.displayAndPrompt,
        ),
        _rule('sent', '/cat/g', 'SENT', scope: RegexScope.prompt),
        _rule('kept', '/cat/g', 'KEPT', scope: RegexScope.message),
        _rule('off', '/cat/g', 'OFF', enabled: false),
        _rule('unchosen', '/cat/g', 'UNCHOSEN'),
      ]);
      await show(
        [_turn('a', 'my cat', 'your cat')],
        ruleIds: ['shown', 'users', 'sent', 'kept', 'off', 'gone'],
      );

      expect(display.of(_opening, '开场 cat'), '开场 dog');
      expect(display.of(_user('a'), 'my cat'), 'my 旅人');
      // Settled replies were rewritten for keeping when they arrived.
      expect(display.of(_reply('a'), 'your cat'), 'your dog');
      expect(notified, 1);
      // A message never shown before shows as kept.
      expect(display.of(_reply('b'), 'cat'), 'cat');
    },
  );

  test('rules run in the order the conversation chose them', () async {
    open([_rule('first', '/a/g', 'b'), _rule('second', '/b/g', 'c')]);
    await show([_turn('a', '', 'ab')], ruleIds: ['first', 'second']);
    expect(display.of(_reply('a'), 'ab'), 'cc');

    await show([_turn('a', '', 'ab')], ruleIds: ['second', 'first']);
    expect(display.of(_reply('a'), 'ab'), 'bc');
  });

  test('depth is counted from the newest message', () async {
    open([_rule('recent', '/x/', 'y', maxDepth: 1)]);
    final first = [_turn('a', 'x', 'x 1')];
    await show(first, ruleIds: ['recent'], opening: 'x 0');
    expect(display.of(_opening, 'x 0'), 'x 0');
    expect(display.of(_reply('a'), 'x 1'), 'y 1');

    // As the conversation grows the same message moves out of reach.
    await show(
      [...first, _turn('b', 'x', 'x 2')],
      ruleIds: ['recent'],
      opening: 'x 0',
    );
    expect(display.of(_reply('a'), 'x 1'), 'x 1');
    expect(display.of(_reply('b'), 'x 2'), 'y 2');
  });

  test(
    'unchanged messages are not worked out again as a reply is written',
    () async {
      open([_rule('shown', '/cat/g', 'dog')]);
      final done = _turn('a', 'q', 'cat one');
      await show([done], ruleIds: ['shown']);
      matcher.asked.clear();

      await show([done], ruleIds: ['shown']);
      expect(matcher.asked, isEmpty);
      expect(notified, 1);

      await show(
        [done, _turn('b', 'q', 'cat', status: ChatTurnStatus.generating)],
        ruleIds: ['shown'],
      );
      // Once for what is being written, and nothing for what was there.
      expect(matcher.asked, ['cat']);
      expect(display.of(_reply('b'), 'cat'), 'dog');
    },
  );

  test('a reply being written shows the way it will be kept', () async {
    open([
      _rule('think', '/<think>.*?</think>/gs', '', scope: RegexScope.message),
      _rule('shown', '/好/g', '很好'),
    ]);
    const raw = '<think>想</think>好';
    await show(
      [_turn('a', 'q', raw, status: ChatTurnStatus.generating)],
      ruleIds: ['think', 'shown'],
    );
    expect(display.of(_reply('a'), raw), '很好');

    // Until the longer text is worked out, what showed before stays.
    const longer = '$raw的';
    display.show(
      chatDisplayLines(
        sessionId: _session,
        opening: '',
        turns: [_turn('a', 'q', longer, status: ChatTurnStatus.generating)],
      ),
      ruleIds: ['think', 'shown'],
      // 与上一帧相同的宏上下文；换名字会正确作废旧显示结果。
      macros: () => MacroContext(charName: '青禾', userName: '旅人'),
    );
    expect(display.of(_reply('a'), longer), '很好');
    await _tick();
    expect(display.of(_reply('a'), longer), '很好的');

    // Kept as written after all, it is not rewritten for keeping twice.
    await show([_turn('a', 'q', longer)], ruleIds: ['think', 'shown']);
    expect(display.of(_reply('a'), longer), '<think>想</think>很好的');
  });

  test('a rule changed in the workshop shows at once', () async {
    final rule = _rule('shown', '/cat/g', 'dog');
    open([rule]);
    final turns = [_turn('a', 'q', 'cat')];
    await show(turns, ruleIds: ['shown']);
    expect(display.of(_reply('a'), 'cat'), 'dog');

    await resources.update(rule.copyWith(replacement: 'bird'));
    await _tick();
    expect(display.of(_reply('a'), 'cat'), 'bird');
    expect(notified, 2);

    await resources.delete(resources.catalog.regexRules.single);
    await _tick();
    expect(display.of(_reply('a'), 'cat'), 'cat');
    expect(notified, 3);
  });

  test('dropping the rules from the conversation shows it as kept', () async {
    open([_rule('shown', '/cat/g', 'dog')]);
    final turns = [_turn('a', 'q', 'cat')];
    await show(turns, ruleIds: ['shown']);
    expect(display.of(_reply('a'), 'cat'), 'dog');

    await show(turns);
    expect(display.of(_reply('a'), 'cat'), 'cat');
  });

  test('a rule that cannot run is left out, the others still apply', () async {
    open([_rule('broken', '/(/g', ''), _rule('shown', '/cat/g', 'dog')]);
    final turns = [_turn('a', 'q', 'cat')];
    await show(turns, ruleIds: ['broken', 'shown']);
    expect(display.of(_reply('a'), 'cat'), 'dog');

    // Not tried again until the rules change.
    matcher.asked.clear();
    await show(
      [...turns, _turn('b', 'q', 'cat')],
      ruleIds: ['broken', 'shown'],
    );
    expect(matcher.asked, ['cat']);

    await resources.update(
      resources.catalog.regexRules.first.copyWith(pattern: '/c/g'),
    );
    await _tick();
    expect(display.of(_reply('a'), 'cat'), 'at');
  });

  test(
    'when matching fails altogether the conversation shows as kept',
    () async {
      open([_rule('shown', '/cat/g', 'dog')]);
      matcher.failure = RegexFailureKind.timeout;
      await show([_turn('a', 'q', 'cat')], ruleIds: ['shown']);

      expect(display.of(_reply('a'), 'cat'), 'cat');
      expect(matcher.asked, hasLength(1));
    },
  );

  test('a catalog that cannot be read leaves the text as kept', () async {
    open([_rule('shown', '/cat/g', 'dog')]);
    resources.failLoad = true;
    final turns = [_turn('a', 'q', 'cat')];
    await show(turns, ruleIds: ['shown']);
    expect(display.of(_reply('a'), 'cat'), 'cat');

    // Read again once the catalog changes.
    resources.failLoad = false;
    resources.notifyChanged();
    await _tick();
    expect(display.of(_reply('a'), 'cat'), 'dog');
  });

  test('without a matcher nothing is rewritten or read', () async {
    final resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        revision: 1,
        regexRules: [_rule('shown', '/cat/g', 'dog')],
      ),
    );
    final display = ChatDisplayText(resources: resources);
    addTearDown(display.dispose);
    display.show(
      chatDisplayLines(sessionId: _session, opening: 'cat', turns: const []),
      ruleIds: ['shown'],
      macros: () => MacroContext(charName: '青禾'),
    );
    await _tick();

    expect(display.of(_opening, 'cat'), 'cat');
    expect(resources.loads, 0);
  });
}
