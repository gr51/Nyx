// 验证正则规则与目录 JSON 的互换、对多余或缺失字段的拒绝，以及旧版定长匹配式升级后的等效行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';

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
