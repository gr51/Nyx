// 合并正则的本地编辑与原始来源，保留未知字段、未支持 placement 及未改动的原始值。
import 'dart:convert';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/regex_rules.dart';
import 'regex_script_source_codec.dart';
import 'st_regex_importer.dart';

Map<String, Object?> exportStRegexScript(RegexRule rule) {
  // No ST flag represents the literal mode of Nyx's oldest rules.
  if (rule.literalReplacement) {
    throw ArgumentError('Literal replacement cannot be represented');
  }
  final current = _projection(rule);
  final source = rule.scriptSource;
  if (source == null) {
    return current;
  }
  final raw = readRegexScriptSource(source);
  final original = importStRegexScripts(
    utf8.encode(source.document),
    name: source.fallbackName,
    newId: () => rule.id,
  ).single;
  final before = _projection(original);
  // Nyx used to accept `d` without effect. Keep that export baseline so a
  // locally disabled `d` rule cannot accidentally export as active.
  if (!original.enabled &&
      raw['disabled'] != true &&
      _acceptedWithIgnoredIndices(original)) {
    before['disabled'] = false;
  }
  final placementChanged = !_same(current['placement'], before['placement']);
  final scopeChanged = rule.scope != original.scope;
  final rawPlacements = raw['placement'];
  // Placement 0 implies both scope flags. Once either scope or placement is
  // edited, express the equivalent flags explicitly and retire that code.
  final retireDisplay =
      rawPlacements is List &&
      rawPlacements.any((value) => value is int && value == 0) &&
      (placementChanged || scopeChanged);
  return {
    ...raw,
    for (final entry in current.entries)
      if (!_same(entry.value, before[entry.key])) entry.key: entry.value,
    if (placementChanged || retireDisplay)
      'placement': _mergePlacements(rawPlacements, rule.scriptPlacements),
    if (retireDisplay) ...{
      'markdownOnly': current['markdownOnly'],
      'promptOnly': current['promptOnly'],
    },
    // A broken source pattern may have been disabled by the importer rather
    // than its flag. Fixing the pattern must not silently enable that script.
    if (rule.pattern != original.pattern || rule.macroMode != original.macroMode)
      'disabled': !rule.enabled,
  };
}

// The temporary pattern is only compiled for legacy export comparison. The
// rule itself and its exported pattern always retain every original flag.
bool _acceptedWithIgnoredIndices(RegexRule rule) {
  final pattern = rule.pattern;
  final close = pattern.lastIndexOf('/');
  if (!pattern.startsWith('/') || close < 2) return false;
  final indicesFlag = pattern.indexOf('d', close + 1);
  if (indicesFlag < 0) return false;
  final legacyPattern = pattern.replaceRange(indicesFlag, indicesFlag + 1, '');
  return diagnoseRegexRulePattern(legacyPattern, rule.macroMode) == null;
}

bool _same(Object? left, Object? right) => jsonEncode(left) == jsonEncode(right);

/// Unknown future/legacy codes stay in their relative positions even when
/// the known placements are edited. They never enter the execution projection.
List<Object?> _mergePlacements(Object? raw, List<RegexScriptPlacement> current) {
  final incoming = current.iterator;
  final merged = <Object?>[];
  if (raw is List) {
    for (final value in raw) {
      final known =
          value is int &&
          (value == 0 || RegexScriptPlacement.values.any((p) => p.code == value));
      if (!known) {
        merged.add(value);
      } else if (incoming.moveNext()) {
        merged.add(incoming.current.code);
      }
    }
  }
  while (incoming.moveNext()) {
    merged.add(incoming.current.code);
  }
  return merged;
}

Map<String, Object?> _projection(RegexRule rule) => {
  'scriptName': rule.name,
  'findRegex': rule.pattern,
  'replaceString': rule.replacement,
  'trimStrings': rule.trimStrings,
  'placement': [for (final placement in rule.scriptPlacements) placement.code],
  'scriptType': rule.scriptType.code,
  'markdownOnly':
      rule.scope == RegexScope.display ||
      rule.scope == RegexScope.displayAndPrompt,
  'promptOnly':
      rule.scope == RegexScope.prompt ||
      rule.scope == RegexScope.displayAndPrompt,
  'disabled': !rule.enabled,
  'runOnEdit': rule.runOnEdit,
  'substituteRegex': switch (rule.macroMode) {
    RegexMacroMode.none => 0,
    RegexMacroMode.raw => 1,
    RegexMacroMode.escaped => 2,
  },
  'minDepth': rule.minDepth,
  'maxDepth': rule.maxDepth,
};
