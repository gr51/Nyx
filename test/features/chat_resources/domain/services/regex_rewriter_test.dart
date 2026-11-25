// 验证规则的改写：适用的阶段、文本与深度，分组、整段匹配、剔除与宏的代入，逐条接力，以及失败时指明规则。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../../../../support/inline_regex_matcher.dart';

RegexRule _rule(
  String pattern,
  String replacement, {
  String id = 'rule',
  List<RegexPlacement> placements = const [RegexPlacement.aiOutput],
  RegexScope scope = RegexScope.message,
  bool enabled = true,
  List<String> trims = const [],
  RegexMacroMode macroMode = RegexMacroMode.none,
  int? minDepth,
  int? maxDepth,
}) => RegexRule(
  id: id,
  name: id,
  pattern: pattern,
  replacement: replacement,
  placements: placements,
  scope: scope,
  enabled: enabled,
  trimStrings: trims,
  macroMode: macroMode,
  minDepth: minDepth,
  maxDepth: maxDepth,
);

final _macros = MacroContext(charName: '青禾', userName: '旅人');

void main() {
  late InlineRegexMatcher matcher;
  late RegexRewriter rewriter;
  setUp(() {
    matcher = InlineRegexMatcher();
    rewriter = RegexRewriter(matcher);
  });

  Future<String> reply(
    String text,
    List<RegexRule> rules, {
    MacroContext? macros,
  }) => rewriter.rewriteOne(
    text,
    rules,
    stage: RegexStage.message,
    placement: RegexPlacement.aiOutput,
    macros: macros,
  );

  group('which rules run', () {
    test('each scope runs at its own stages', () {
      bool runs(RegexScope scope, RegexStage stage, RegexPlacement placement) =>
          regexRuleApplies(
            _rule('a', '', scope: scope, placements: RegexPlacement.values),
            stage: stage,
            placement: placement,
          );
      for (final (scope, stages) in [
        (RegexScope.message, [RegexStage.message]),
        (RegexScope.display, [RegexStage.display]),
        (RegexScope.prompt, [RegexStage.prompt]),
        (RegexScope.displayAndPrompt, [RegexStage.display, RegexStage.prompt]),
      ]) {
        for (final stage in RegexStage.values) {
          expect(
            runs(scope, stage, RegexPlacement.aiOutput),
            stages.contains(stage),
            reason: '${scope.name} at ${stage.name}',
          );
        }
      }
      // Worldbook text exists only in the request.
      expect(
        runs(RegexScope.message, RegexStage.prompt, RegexPlacement.worldInfo),
        isTrue,
      );
      expect(
        runs(RegexScope.display, RegexStage.prompt, RegexPlacement.worldInfo),
        isFalse,
      );
    });

    test('a rule reads only the texts it names, and not when switched off', () {
      final rule = _rule('a', '');
      bool runs(RegexRule rule, RegexPlacement placement) => regexRuleApplies(
        rule,
        stage: RegexStage.message,
        placement: placement,
      );
      expect(runs(rule, RegexPlacement.aiOutput), isTrue);
      expect(runs(rule, RegexPlacement.userInput), isFalse);
      expect(
        runs(rule.copyWith(enabled: false), RegexPlacement.aiOutput),
        isFalse,
      );
    });

    test('depth limits are inclusive and pass text that has no depth', () {
      final rule = _rule('a', '', minDepth: 1, maxDepth: 3);
      bool runs(int? depth) => regexRuleApplies(
        rule,
        stage: RegexStage.message,
        placement: RegexPlacement.aiOutput,
        depth: depth,
      );
      expect(
        [for (var depth = 0; depth < 5; depth++) runs(depth)],
        [false, true, true, true, false],
      );
      expect(runs(null), isTrue);
    });
  });

  group('replacing', () {
    test(
      'a global pattern replaces every match, a bare one the first',
      () async {
        expect(await reply('a-a-a', [_rule('/a/g', 'b')]), 'b-b-b');
        expect(await reply('a-a-a', [_rule('a', 'b')]), 'b-a-a');
        expect(await reply('A-a', [_rule('/a/gi', 'b')]), 'b-b');
        expect(await reply('no match', [_rule('/x/g', 'y')]), 'no match');
        // An empty replacement deletes.
        expect(
          await reply('前<think>想\n想</think>后', [
            _rule('/<think>.*?</think>/gs', ''),
          ]),
          '前后',
        );
      },
    );

    test('groups, named groups and the whole match are put in', () async {
      expect(
        await reply('2026-03', [_rule(r'/(\d+)-(\d+)/', r'$2/$1 [$0]')]),
        '03/2026 [2026-03]',
      );
      expect(
        await reply('key=value', [
          _rule(r'/(?<k>\w+)=(?<v>\w+)/', r'$<v>:$<k>'),
        ]),
        'value:key',
      );
      expect(
        await reply('abc', [_rule('/b/', '[{{match}}|{{MATCH}}]')]),
        'a[b|b]c',
      );
      // A group that took no part, or that does not exist, leaves nothing.
      expect(await reply('a', [_rule('/(a)|(b)/', r'<$2$9$<none>>')]), '<>');
    });

    test(
      'replacement tokens follow the SillyTavern callback, not JS strings',
      () async {
        expect(
          await reply('cat', [_rule('/cat/', r'$$ | $& | $0 | {{match}}')]),
          r'$$ | $& | cat | cat',
        );
        expect(await reply('cat', [_rule('/(cat)/', r'$$1')]), r'$cat');
      },
    );

    test(
      'literal replacements do not interpret captures or match macros',
      () async {
        const text = r'$0 $1 $<name> $$ $& {{match}}';
        final literal = _rule('/cat/', text).copyWith(literalReplacement: true);
        expect(await reply('cat', [literal]), text);
        expect(await reply('cat cat', [literal]), '$text cat');
        expect(
          await reply('cat', [
            literal.copyWith(replacement: '{{char}} {{match}}'),
          ], macros: _macros),
          '{{char}} {{match}}',
        );
        expect(literal.copyWith(name: 'renamed').literalReplacement, isTrue);
        expect(
          await reply('cat', [literal.copyWith(literalReplacement: false)]),
          r'cat   $$ $& cat',
        );
      },
    );

    test('trim strings are taken out of what groups captured', () async {
      expect(
        await reply('say "hello, world"', [
          _rule('/"(.*)"/', r'($1)', trims: [',', 'world']),
        ]),
        'say (hello )',
      );
      // Only captures are trimmed, never the surrounding replacement.
      expect(
        await reply('x', [
          _rule('/(x)/', r'x-$1-x', trims: ['x']),
        ]),
        'x--x',
      );
    });

    test('rules hand on what they wrote, in the order given', () async {
      final first = _rule('/a/g', 'b', id: 'first');
      final second = _rule('/b/g', 'c', id: 'second');
      expect(await reply('ab', [first, second]), 'cc');
      expect(await reply('ab', [second, first]), 'bc');
    });

    test(
      'several texts are rewritten at once, each by the rules for it',
      () async {
        final result = await rewriter.rewrite(
          [
            (text: 'aa', placement: RegexPlacement.userInput, depth: 2),
            (text: 'aa', placement: RegexPlacement.aiOutput, depth: 1),
            (text: '', placement: RegexPlacement.aiOutput, depth: 0),
            (text: 'aa', placement: RegexPlacement.worldInfo, depth: null),
          ],
          [
            _rule(
              '/a/g',
              'u',
              scope: RegexScope.prompt,
              placements: [RegexPlacement.userInput],
            ),
            _rule('/a/g', 'r', scope: RegexScope.prompt, maxDepth: 0),
            _rule('/a/g', 'w', placements: [RegexPlacement.worldInfo]),
          ],
          stage: RegexStage.prompt,
        );
        expect(result, ['uu', 'aa', '', 'ww']);
        // One request per rule that had anything to read.
        expect(matcher.asked, ['a', 'a']);
      },
    );
  });

  group('macros', () {
    test('the replacement and trim strings have theirs expanded', () async {
      expect(
        await reply('你好', [
          _rule('/你好/', '{{char}}向{{user}}问好'),
        ], macros: _macros),
        '青禾向旅人问好',
      );
      expect(
        await reply('[青禾!]', [
          _rule(r'/\[(.*)\]/', r'$1', trims: ['{{char}}']),
        ], macros: _macros),
        '!',
      );
      // Without a conversation they stay as written.
      expect(await reply('a', [_rule('/a/', '{{char}}')]), '{{char}}');
    });

    test('the pattern has its own only where the rule asks', () async {
      final macros = MacroContext(charName: 'A.B', userName: '旅人');
      expect(
        await reply('A.B AxB', [_rule('/{{char}}/g', '#')], macros: macros),
        'A.B AxB',
      );
      expect(
        await reply('A.B AxB', [
          _rule('/{{char}}/g', '#', macroMode: RegexMacroMode.raw),
        ], macros: macros),
        '# #',
      );
      expect(
        await reply('A.B AxB', [
          _rule('/{{char}}/g', '#', macroMode: RegexMacroMode.escaped),
        ], macros: macros),
        '# AxB',
      );
    });
  });

  group('failing', () {
    test('names the rule that could not be applied', () async {
      Future<void> fails(
        Future<String> attempt,
        RegexFailureKind kind,
        String id,
      ) => expectLater(
        attempt,
        throwsA(
          isA<RegexFailure>()
              .having((failure) => failure.kind, 'kind', kind)
              .having((failure) => failure.ruleId, 'ruleId', id),
        ),
      );
      final sound = _rule('/a/g', 'b', id: 'sound');
      await fails(
        reply('a', [sound, _rule('/(/g', '', id: 'broken')]),
        RegexFailureKind.invalid,
        'broken',
      );
      await fails(
        reply('b', [sound, _rule('/b/x', '', id: 'flag')]),
        RegexFailureKind.invalid,
        'flag',
      );
      matcher.failure = RegexFailureKind.timeout;
      await fails(reply('a', [sound]), RegexFailureKind.timeout, 'sound');
    });

    test('a result that outgrows its limit is refused', () async {
      final big = ''.padRight(RegexRewriter.maxResultLength ~/ 2 + 1, 'x');
      await expectLater(
        reply('aa', [_rule('/a/g', big)]),
        throwsA(
          isA<RegexFailure>().having(
            (failure) => failure.kind,
            'kind',
            RegexFailureKind.tooLarge,
          ),
        ),
      );
    });
  });
}
