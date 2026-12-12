// 按顺序把正则规则用到一批文本上：筛选适用的规则，代入分组、整段匹配与宏，逐条接力。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';

import '../models/regex_rule_options.dart';
import '../models/resource_catalog_snapshot.dart';
import 'regex_matcher.dart';
import 'regex_pattern.dart';
import 'regex_script_compiler.dart';

/// A text rules may rewrite, and what decides which of them do.
typedef RegexSubject = ({String text, RegexPlacement placement, num? depth});

final _wholeMatch = RegExp(r'\{\{match\}\}', caseSensitive: false);
final _reference = RegExp(r'\$(\d+)|\$<([^>]+)>');

/// Whether [rule] runs at [stage] on text of [placement] lying [depth]
/// messages back from the latest; a null [depth] passes every depth limit.
bool regexRuleApplies(
  RegexRule rule, {
  required RegexStage stage,
  required RegexPlacement placement,
  num? depth,
  bool isEdit = false,
}) {
  if (!rule.canExecute || !rule.placements.contains(placement)) {
    return false;
  }
  if (isEdit && !rule.runOnEdit) {
    return false;
  }
  final scope = rule.scope;
  final staged = switch (stage) {
    RegexStage.message => scope == RegexScope.message,
    RegexStage.display =>
      scope == RegexScope.display || scope == RegexScope.displayAndPrompt,
    RegexStage.prompt =>
      scope == RegexScope.prompt ||
          scope == RegexScope.displayAndPrompt ||
          // Worldbook text exists only in the request, so that is where a
          // rule meant for the text itself reaches it.
          (scope == RegexScope.message &&
              placement == RegexPlacement.worldInfo),
  };
  if (!staged) {
    return false;
  }
  if (depth == null) {
    return true;
  }
  final min = rule.minDepth;
  final max = rule.maxDepth;
  return (min == null || depth >= min) && (max == null || depth <= max);
}

/// Applies rules the way SillyTavern does: one after another, each reading
/// what the one before it wrote.
final class RegexRewriter {
  const RegexRewriter(
    this._matcher, {
    this.order = RegexExecutionOrder.resourceList,
  });

  /// What one text may grow to, in UTF-16 code units.
  static const maxResultLength = 1024 * 1024;

  final RegexMatcher _matcher;
  final RegexExecutionOrder order;

  /// [subjects] as [rules] leave them at [stage], in the same order. Throws
  /// [RegexFailure] naming the rule that could not be applied; nothing is
  /// rewritten in part.
  Future<List<String>> rewrite(
    List<RegexSubject> subjects,
    List<RegexRule> rules, {
    required RegexStage stage,
    MacroContext? macros,
    bool isEdit = false,
  }) async {
    final texts = [for (final subject in subjects) subject.text];
    if (texts.any((text) => text.length > maxResultLength)) {
      throw const RegexFailure(RegexFailureKind.tooLarge);
    }
    for (final rule in compileRegexScripts(rules, order: order)) {
      final targets = [
        for (final (index, subject) in subjects.indexed)
          if (texts[index].isNotEmpty &&
              regexRuleApplies(
                rule,
                stage: stage,
                placement: subject.placement,
                depth: subject.depth,
                isEdit: isEdit,
              ))
            index,
      ];
      if (targets.isEmpty) {
        continue;
      }
      try {
        final found = await _matcher.find(_pattern(rule, macros), [
          for (final index in targets) texts[index],
        ]);
        for (final (position, index) in targets.indexed) {
          texts[index] = _replace(
            texts[index],
            found[position],
            rule.replacement,
            rule.trimStrings,
            macros,
            rule.literalReplacement,
          );
        }
      } on RegexFailure catch (failure) {
        throw RegexFailure(
          failure.kind,
          ruleId: rule.id,
          patternProblem: failure.patternProblem,
        );
      } on RegexPatternProblem catch (problem) {
        throw RegexFailure(
          RegexFailureKind.invalid,
          ruleId: rule.id,
          patternProblem: problem,
        );
      } on FormatException {
        throw RegexFailure(RegexFailureKind.invalid, ruleId: rule.id);
      }
    }
    if (texts.any((text) => text.length > maxResultLength)) {
      throw const RegexFailure(RegexFailureKind.tooLarge);
    }
    return texts;
  }

  /// Formats [text] with display/prompt regex rules for an explicit [source]
  /// and [destination], then expands macros. Never mutates stored messages or
  /// rules.
  Future<String> formatRegexedString(
    String text,
    List<RegexRule> rules, {
    required RegexPlacement source,
    required RegexDestination destination,
    num? depth,
    MacroContext? macros,
  }) async {
    final rewritten = await rewriteOne(
      text,
      // Unlike actual worldbook insertion, this is an explicit projection:
      // message-scope rules must not run at a display/prompt destination.
      rules.where((rule) => rule.scope != RegexScope.message).toList(),
      stage: destination.stage,
      placement: source,
      depth: depth,
      macros: macros,
    );
    // The public formatter expands the resulting text after replacement too.
    // No variable write resolver is supplied to this read-only projection.
    final result = macros == null ? rewritten : expandMacros(rewritten, macros);
    if (result.length > maxResultLength) {
      throw const RegexFailure(RegexFailureKind.tooLarge);
    }
    return result;
  }

  /// Forwarding alias for [formatRegexedString].
  Future<String> formatAsTavernRegexedString(
    String text,
    List<RegexRule> rules, {
    required RegexPlacement source,
    required RegexDestination destination,
    num? depth,
    MacroContext? macros,
  }) => formatRegexedString(
    text,
    rules,
    source: source,
    destination: destination,
    depth: depth,
    macros: macros,
  );

  /// One text through [rules]; see [rewrite].
  Future<String> rewriteOne(
    String text,
    List<RegexRule> rules, {
    required RegexStage stage,
    required RegexPlacement placement,
    num? depth,
    MacroContext? macros,
    bool isEdit = false,
  }) async => (await rewrite(
    [(text: text, placement: placement, depth: depth)],
    rules,
    stage: stage,
    macros: macros,
    isEdit: isEdit,
  )).single;

  static RegexPattern _pattern(RegexRule rule, MacroContext? macros) =>
      RegexPattern.parse(switch (rule.macroMode) {
        _ when macros == null => rule.pattern,
        RegexMacroMode.none => rule.pattern,
        RegexMacroMode.raw => expandMacros(rule.pattern, macros),
        RegexMacroMode.escaped => expandMacros(
          rule.pattern,
          macros,
          onValue: escapeForRegex,
        ),
      });

  static String _replace(
    String text,
    List<RegexHit> hits,
    String replacement,
    List<String> trims,
    MacroContext? macros,
    bool literalReplacement,
  ) {
    if (hits.isEmpty) {
      return text;
    }
    final template = literalReplacement
        ? replacement
        : replacement.replaceAll(_wholeMatch, r'$0');
    final output = _RewriteBuffer();
    var index = 0;
    for (final hit in hits) {
      output.writeSlice(text, index, hit.start);
      if (literalReplacement) {
        output.write(template);
      } else if (macros == null) {
        _writeGroups(output, template, hit, trims, null);
      } else {
        // Macros can shrink a piece to fit the remaining output budget, but
        // expandMacros leaves inputs above the full limit unchanged.
        final piece = _RewriteBuffer();
        _writeGroups(piece, template, hit, trims, macros);
        output.write(expandMacros(piece.toString(), macros));
      }
      index = hit.end;
    }
    output.writeSlice(text, index, text.length);
    return output.toString();
  }

  static void _writeGroups(
    _RewriteBuffer output,
    String template,
    RegexHit hit,
    List<String> trims,
    MacroContext? macros,
  ) {
    var index = 0;
    for (final reference in _reference.allMatches(template)) {
      output.writeSlice(template, index, reference.start);
      final number = reference[1];
      final captured = number == null
          ? hit.named[reference[2]]
          : _numbered(hit, number);
      if (captured != null && captured.isNotEmpty) {
        var trimmed = captured;
        for (final trim in trims) {
          final expanded = macros == null ? trim : expandMacros(trim, macros);
          if (expanded.isNotEmpty) {
            trimmed = trimmed.replaceAll(expanded, '');
          }
        }
        output.write(trimmed);
      }
      index = reference.end;
    }
    output.writeSlice(template, index, template.length);
  }

  static String? _numbered(RegexHit hit, String number) {
    final index = int.tryParse(number);
    return index == null || index >= hit.groups.length
        ? null
        : hit.groups[index];
  }
}

/// Checks the budget before copying a slice or appending a capture.
final class _RewriteBuffer {
  final _buffer = StringBuffer();

  void write(String value) {
    _requireRoom(value.length);
    _buffer.write(value);
  }

  void writeSlice(String source, int start, int end) {
    _requireRoom(end - start);
    if (start != end) _buffer.write(source.substring(start, end));
  }

  void _requireRoom(int length) {
    if (length > RegexRewriter.maxResultLength - _buffer.length) {
      throw const RegexFailure(RegexFailureKind.tooLarge);
    }
  }

  @override
  String toString() => _buffer.toString();
}
