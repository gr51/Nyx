// 验证正则的稳定分组顺序、旧列表兼容及不可执行来源不进入任何改写阶段。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_script_compiler.dart';

import '../../../../support/inline_regex_matcher.dart';

RegexRule _rule(String id, RegexScriptType type) => RegexRule(
  id: id,
  name: id,
  pattern: '/a/g',
  replacement: 'b',
  scriptType: type,
);

void main() {
  test('defaults to resource order and keeps categories internally stable', () {
    final rules = [
      _rule('s1', RegexScriptType.scoped),
      _rule('g1', RegexScriptType.global),
      _rule('p1', RegexScriptType.preset),
      _rule('g2', RegexScriptType.global),
      _rule('s2', RegexScriptType.scoped),
      _rule('p2', RegexScriptType.preset),
    ];
    final original = List<RegexRule>.of(rules);
    expect(compileRegexScripts(rules), original);
    final grouped = compileRegexScripts(
      rules,
      order: RegexExecutionOrder.globalPresetScoped,
    );
    expect(grouped.map((rule) => rule.id), ['g1', 'g2', 'p1', 'p2', 's1', 's2']);
    expect(rules, original);
    expect(() => grouped.clear(), throwsUnsupportedError);
    expect(
      compileRegexScripts([], order: RegexExecutionOrder.globalPresetScoped),
      isEmpty,
    );
  });

  test('the rewriter applies its configured order to sequential results', () async {
    final scoped = _rule('s', RegexScriptType.scoped).copyWith(
      pattern: '/b/g',
      replacement: 'c',
    );
    final global = _rule('g', RegexScriptType.global);
    final preset = _rule('p', RegexScriptType.preset).copyWith(
      pattern: '/c/g',
      replacement: 'd',
    );
    final rules = [scoped, preset, global];
    Future<String> rewrite(RegexExecutionOrder order) => RegexRewriter(
      InlineRegexMatcher(),
      order: order,
    ).rewriteOne(
      'a',
      rules,
      stage: RegexStage.message,
      placement: RegexPlacement.aiOutput,
    );
    expect(await rewrite(RegexExecutionOrder.resourceList), 'b');
    // global a -> b, preset leaves b, scoped b -> c.
    expect(await rewrite(RegexExecutionOrder.globalPresetScoped), 'c');
  });

  test('unsafe placements and unknown types never reach matching', () async {
    final matcher = InlineRegexMatcher();
    final rewriter = RegexRewriter(matcher);
    final base = _rule('g', RegexScriptType.global).copyWith(pattern: '/(/g');
    final rules = [
      base.copyWith(scriptPlacements: [RegexScriptPlacement.slashCommand]),
      base.copyWith(scriptPlacements: [RegexScriptPlacement.reasoning]),
      base.copyWith(scriptPlacements: [
        RegexScriptPlacement.slashCommand,
        RegexScriptPlacement.reasoning,
      ]),
      base.copyWith(scriptPlacements: []),
      base.copyWith(scriptType: RegexScriptType.unknown),
      base.copyWith(enabled: false),
    ];
    for (final order in RegexExecutionOrder.values) {
      expect(compileRegexScripts(rules, order: order), isEmpty);
    }
    for (final stage in RegexStage.values) {
      for (final placement in RegexPlacement.values) {
        for (final rule in rules) {
          expect(
            regexRuleApplies(rule, stage: stage, placement: placement),
            isFalse,
          );
        }
        expect(
          await rewriter.rewriteOne('a', rules, stage: stage, placement: placement),
          'a',
        );
      }
    }
    expect(matcher.asked, isEmpty);
  });

  test('mixed targets execute only their safe projection', () async {
    final rule = _rule('mixed', RegexScriptType.global).copyWith(
      scriptPlacements: RegexScriptPlacement.values,
    );
    expect(rule.placements, RegexPlacement.values);
    expect(compileRegexScripts([rule]), [rule]);
    final matcher = InlineRegexMatcher();
    final results = await RegexRewriter(matcher).rewrite(
      [
        for (final placement in RegexPlacement.values)
          (text: 'a', placement: placement, depth: 0),
      ],
      [rule],
      stage: RegexStage.message,
    );
    expect(results, ['b', 'b', 'b']);
    expect(matcher.asked, ['a']);
  });

  test('compilation bounds even disabled input before filtering', () {
    final disabled = _rule('off', RegexScriptType.global).copyWith(enabled: false);
    expect(
      () => compileRegexScripts(List.filled(
        ResourceCatalogLimits.resourcesPerKind + 1,
        disabled,
      )),
      throwsA(isA<RegexFailure>().having(
        (error) => error.kind, 'kind', RegexFailureKind.tooLarge,
      )),
    );
  });
}
