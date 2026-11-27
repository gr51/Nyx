// 提供新正则规则的草稿与检查规则内容的约束，供编辑、导入和存储共用。
import 'dart:convert';

import '../models/regex_rule_options.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';
import 'regex_pattern.dart';

enum RegexRuleProblem { invalid, tooLarge }

/// Checks a bounded written pattern; a conversation supplies macro values later.
RegexPatternProblem? diagnoseRegexRulePattern(
  String pattern,
  RegexMacroMode macroMode,
) => RegexPattern.diagnose(
  pattern,
  checkSyntax: macroMode == RegexMacroMode.none,
);

/// A rule to start from: it tidies what is shown of the replies and changes
/// nothing that is kept or sent.
RegexRule newRegexRule(String id) => RegexRule(
  id: id,
  name: '',
  pattern: '',
  replacement: '',
  placements: const [RegexPlacement.aiOutput],
  scope: RegexScope.display,
);

/// Finds what keeps [rule] from being stored, or null when it is sound. Its
/// name and identity are checked elsewhere, and whether the pattern compiles
/// is found out where it is written and where it runs.
RegexRuleProblem? checkRegexRule(RegexRule rule) {
  final source = rule.scriptSource;
  if ((source != null &&
          (source.document.length > ResourceCatalogLimits.regexSourceBytes ||
              utf8.encode(source.document).length >
                  ResourceCatalogLimits.regexSourceBytes)) ||
      rule.scriptPlacements.length > RegexScriptPlacement.values.length ||
      rule.pattern.length > ResourceCatalogLimits.pattern ||
      rule.replacement.length > ResourceCatalogLimits.replacement ||
      rule.trimStrings.length > ResourceCatalogLimits.trimStrings ||
      rule.trimStrings.any(
        (trim) => trim.length > ResourceCatalogLimits.trimString,
      )) {
    return RegexRuleProblem.tooLarge;
  }
  if (rule.pattern.isEmpty ||
      rule.pattern.contains('\u0000') ||
      rule.replacement.contains('\u0000') ||
      rule.trimStrings.any((trim) => trim.isEmpty || trim.contains('\u0000')) ||
      rule.scriptPlacements.toSet().length != rule.scriptPlacements.length ||
      (source != null &&
          !ResourceCatalogLimits.validLabel(
            source.fallbackName,
            ResourceCatalogLimits.name,
          )) ||
      !_depth(rule.minDepth) ||
      !_depth(rule.maxDepth)) {
    return RegexRuleProblem.invalid;
  }
  return null;
}

/// Splits what was typed one per line into the strings to trim, dropping
/// empty lines and repeats. Spaces count: they may be what is to go.
List<String> regexTrimStringsFromText(String text) => {
  for (final line in text.split('\n'))
    if (line.isNotEmpty) line,
}.toList();

/// What is wrong with [trims] as typed, or null. Texts are shown to the user.
String? regexTrimStringsProblem(List<String> trims) {
  if (trims.length > ResourceCatalogLimits.trimStrings) {
    return '最多 ${ResourceCatalogLimits.trimStrings} 行';
  }
  return trims.any(
        (trim) =>
            trim.length > ResourceCatalogLimits.trimString ||
            trim.contains('\u0000'),
      )
      ? '每行最多 ${ResourceCatalogLimits.trimString} 个字符'
      : null;
}

bool _depth(int? value) =>
    value == null || (value >= 0 && value <= ResourceCatalogLimits.regexDepth);
