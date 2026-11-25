// 提供就地匹配的正则替身：测试用的假时钟推不动后台 isolate，这里直接在当前 isolate 里匹配。
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';

class InlineRegexMatcher implements RegexMatcher {
  /// Every pattern asked for, as its source.
  final List<String> asked = [];

  /// Makes every request fail this way.
  RegexFailureKind? failure;

  @override
  Future<List<List<RegexHit>>> find(
    RegexPattern pattern,
    List<String> texts,
  ) async {
    asked.add(pattern.source);
    if (failure case final kind?) throw RegexFailure(kind);
    final RegExp expression;
    try {
      expression = pattern.compile();
    } on FormatException {
      throw const RegexFailure(RegexFailureKind.invalid);
    }
    return [
      for (final text in texts)
        findRegexHits(expression, text, global: pattern.global),
    ];
  }
}
