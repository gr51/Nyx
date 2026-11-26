// 验证正则规则与目录 JSON 的互换、对多余或缺失字段的拒绝，以及旧版定长匹配式升级后的等效行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../../../../support/inline_regex_matcher.dart';

final _full = RegexRule(
  id: 'r',
  name: '编号',
  revision: 4,
  pattern: r'/(\d{2})/g',
  replacement: r'#$1',
  trimStrings: const ['0', ' '],
  placements: const [RegexPlacement.worldInfo, RegexPlacement.userInput],
  scope: RegexScope.displayAndPrompt,
  enabled: false,
  runOnEdit: true,
  macroMode: RegexMacroMode.escaped,
  minDepth: 1,
  maxDepth: 4,
);

void main() {
  test('a rule survives the round trip whole', () {
    expect(RegexRuleMapper.decode(RegexRuleMapper.encode(_full)), _full);
    final plain = RegexRule(id: 'p', name: '默认', pattern: 'a', replacement: '');
    final encoded = RegexRuleMapper.encode(plain);
    expect(encoded['minDepth'], isNull);
    expect(encoded['placements'], ['userInput', 'aiOutput']);
    expect(RegexRuleMapper.decode(encoded), plain);
  });

  test('v5 rules retain capture expansion without the new mode field', () {
    final v5 = RegexRuleMapper.encode(_full)
      ..remove('scriptPlacements')
      ..remove('scriptType')
      ..remove('scriptSource')
      ..remove('literalReplacement');
    expect(RegexRuleMapper.decodeV5(v5), _full);
    expect(() => RegexRuleMapper.decode(v5), throwsFormatException);
    expect(
      () => RegexRuleMapper.decodeV5(RegexRuleMapper.encode(_full)),
      throwsFormatException,
    );
  });

  test(
    'a migrated literal replacement survives save, reload and execution',
    () async {
      const replacement = r'$1 $0 $<name> $$ $& {{match}}';
      final migrated = RegexRuleMapper.decodeLegacy({
        'id': 'old',
        'name': '旧规则',
        'revision': 1,
        'pattern': 'cat',
        'replacement': replacement,
        'enabled': true,
        'order': 0,
      });
      final loaded = RegexRuleMapper.decode(RegexRuleMapper.encode(migrated));
      expect(loaded, migrated);
      final rewriter = RegexRewriter(InlineRegexMatcher());
      expect(
        await rewriter.rewriteOne(
          'cat cat',
          [loaded],
          stage: RegexStage.prompt,
          placement: RegexPlacement.userInput,
        ),
        '$replacement $replacement',
      );
      expect(loaded, isNot(loaded.copyWith(literalReplacement: false)));
    },
  );

  test('unknown, missing and mistyped fields are refused', () {
    final sound = RegexRuleMapper.encode(_full);
    for (final broken in [
      {...sound, 'order': 1},
      {...sound}..remove('scope'),
      {...sound, 'scope': 'everything'},
      {...sound, 'macros': 'maybe'},
      {
        ...sound,
        'placements': ['slashCommand'],
      },
      {...sound, 'placements': 'aiOutput'},
      {...sound, 'trim': 'x'},
      {...sound, 'minDepth': '1'},
      {...sound, 'enabled': 1},
    ]) {
      expect(() => RegexRuleMapper.decode(broken), throwsFormatException);
    }
  });

  test('a rule of the fixed-width days keeps meaning what it meant', () {
    final rule = RegexRuleMapper.decodeLegacy({
      'id': 'old',
      'name': '旧规则',
      'revision': 7,
      'pattern': r'^a.{2}\d$',
      'replacement': r'$1 kept',
      'enabled': false,
      'order': 3,
    });

    expect(
      rule,
      RegexRule(
        id: 'old',
        name: '旧规则',
        revision: 7,
        pattern: r'/^a.{2}\d$/gs',
        replacement: r'$1 kept',
        literalReplacement: true,
        // It only ever rewrote the user's messages on their way out.
        placements: const [RegexPlacement.userInput],
        scope: RegexScope.prompt,
        enabled: false,
      ),
    );
    expect(checkRegexRule(rule), isNull);
    // Every match was replaced, and a dot took line breaks too.
    final pattern = RegexPattern.parse(rule.pattern);
    expect(pattern.global, isTrue);
    expect(pattern.compile().hasMatch('a\n\n7'), isTrue);

    expect(
      () => RegexRuleMapper.decodeLegacy(RegexRuleMapper.encode(_full)),
      throwsFormatException,
    );
  });
}
