// 验证正则规则的约束：新规则的默认值、长度与取值限制，以及剔除文字的逐行读取。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';

final _sound = RegexRule(id: 'r', name: '规则', pattern: '/a/g', replacement: '');

void main() {
  test('a new rule tidies what is shown of replies and nothing else', () {
    final rule = newRegexRule('fresh');
    expect(rule.id, 'fresh');
    expect(rule.scope, RegexScope.display);
    expect(rule.placements, [RegexPlacement.aiOutput]);
    expect(rule.enabled, isTrue);
    expect(rule.revision, 0);
    // Empty until written, so it is not sound yet.
    expect(checkRegexRule(rule), RegexRuleProblem.invalid);
  });

  test('a sound rule passes whether or not its pattern compiles', () {
    expect(checkRegexRule(_sound), isNull);
    // Found out where the pattern is written and where it runs.
    expect(checkRegexRule(_sound.copyWith(pattern: '/(/')), isNull);
    expect(
      checkRegexRule(
        _sound.copyWith(
          pattern: ''.padRight(ResourceCatalogLimits.pattern, 'a'),
          replacement: ''.padRight(ResourceCatalogLimits.replacement, 'b'),
          trimStrings: [
            for (
              var index = 0;
              index < ResourceCatalogLimits.trimStrings;
              index++
            )
              '$index'.padRight(ResourceCatalogLimits.trimString, 'c'),
          ],
          placements: const [],
          minDepth: () => 0,
          maxDepth: () => ResourceCatalogLimits.regexDepth,
        ),
      ),
      isNull,
    );
  });

  test('what is too long is told apart from what is wrong', () {
    for (final rule in [
      _sound.copyWith(
        pattern: ''.padRight(ResourceCatalogLimits.pattern + 1, 'a'),
      ),
      _sound.copyWith(
        replacement: ''.padRight(ResourceCatalogLimits.replacement + 1, 'b'),
      ),
      _sound.copyWith(
        trimStrings: [
          for (
            var index = 0;
            index <= ResourceCatalogLimits.trimStrings;
            index++
          )
            '$index',
        ],
      ),
      _sound.copyWith(
        trimStrings: [''.padRight(ResourceCatalogLimits.trimString + 1, 'c')],
      ),
    ]) {
      expect(checkRegexRule(rule), RegexRuleProblem.tooLarge);
    }
    for (final rule in [
      _sound.copyWith(pattern: ''),
      _sound.copyWith(pattern: 'a\u0000'),
      _sound.copyWith(replacement: '\u0000'),
      _sound.copyWith(trimStrings: ['']),
      _sound.copyWith(trimStrings: ['a\u0000']),
      _sound.copyWith(
        placements: [RegexPlacement.aiOutput, RegexPlacement.aiOutput],
      ),
      _sound.copyWith(minDepth: () => -1),
      _sound.copyWith(maxDepth: () => ResourceCatalogLimits.regexDepth + 1),
    ]) {
      expect(checkRegexRule(rule), RegexRuleProblem.invalid);
    }
  });

  test('trim strings are typed one per line, spaces kept', () {
    expect(regexTrimStringsFromText(''), isEmpty);
    expect(regexTrimStringsFromText(' a \n\nb\n a \nb'), [' a ', 'b']);
    expect(regexTrimStringsProblem(const ['a', 'b']), isNull);
    expect(
      regexTrimStringsProblem([
        for (var index = 0; index <= ResourceCatalogLimits.trimStrings; index++)
          '$index',
      ]),
      '最多 32 行',
    );
    expect(
      regexTrimStringsProblem([
        ''.padRight(ResourceCatalogLimits.trimString + 1, 'c'),
      ]),
      '每行最多 256 个字符',
    );
  });
}
