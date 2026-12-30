// 约定正则匹配的边界：匹配可能失控，实现必须能按时中止；结果只带位置与分组文字。
import 'regex_pattern.dart';

/// One match: where it lies and what its groups captured.
final class RegexHit {
  const RegexHit({
    required this.start,
    required this.end,
    required this.groups,
    this.named = const {},
  });

  final int start;
  final int end;

  /// The whole match, then every numbered group; null where a group took no
  /// part in the match.
  final List<String?> groups;
  final Map<String, String?> named;
}

enum RegexFailureKind {
  /// The pattern does not compile.
  invalid,

  /// Matching did not finish in time, or could not be run at all.
  timeout,

  /// The result outgrew what one text may hold.
  tooLarge,
}

final class RegexFailure implements Exception {
  const RegexFailure(this.kind, {this.ruleId, this.patternProblem});

  final RegexFailureKind kind;

  /// The rule that failed, where one rule among several did.
  final String? ruleId;

  /// Safe detail when parsing an invalid pattern before it can be matched.
  final RegexPatternProblem? patternProblem;

  @override
  String toString() => 'RegexFailure(${kind.name})';
}

/// Finds matches without ever holding up the caller: a pattern written by
/// someone else can take longer than the app will live.
abstract interface class RegexMatcher {
  /// The matches of [pattern] in each of [texts], in their order: all of them
  /// for a global pattern, else the first. Throws [RegexFailure].
  Future<List<List<RegexHit>>> find(RegexPattern pattern, List<String> texts);
}

/// What [expression] matches in [text]. Runs to the end however long that
/// takes, so only a [RegexMatcher] may call it on text it does not control.
List<RegexHit> findRegexHits(
  RegExp expression,
  String text, {
  required bool global,
}) {
  RegexHit hit(RegExpMatch match) => RegexHit(
    start: match.start,
    end: match.end,
    groups: [
      for (var index = 0; index <= match.groupCount; index++) match[index],
    ],
    named: {for (final name in match.groupNames) name: match.namedGroup(name)},
  );
  if (global) {
    return [for (final match in expression.allMatches(text)) hit(match)];
  }
  final first = expression.firstMatch(text);
  return [if (first != null) hit(first)];
}
