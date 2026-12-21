// 解读正则查找式并区分标志兼容性与语法问题，不在验证时执行匹配。

enum RegexPatternIssue {
  unsupportedFlags,
  duplicateFlags,
  invalidFlags,
  invalidSyntax,
}

/// A format failure that does not retain the source expression.
final class RegexPatternProblem extends FormatException {
  const RegexPatternProblem._(this.issue, [this.flags = ''])
    : super('Invalid regex pattern');

  final RegexPatternIssue issue;

  /// Distinct known flags, the first unknown character, or empty for syntax.
  final String flags;
}

/// A pattern as it is to be compiled, with the flags it was written with.
final class RegexPattern {
  const RegexPattern({
    required this.source,
    this.global = false,
    this.ignoreCase = false,
    this.multiLine = false,
    this.dotAll = false,
    this.unicode = false,
  });

  final String source;

  /// Every match is replaced rather than the first alone.
  final bool global;
  final bool ignoreCase;
  final bool multiLine;
  final bool dotAll;
  final bool unicode;

  static const _supportedFlags = 'gimsu';

  /// JS indices, sticky and Unicode sets, and known foreign-engine flags.
  static const _unsupportedFlags = 'dyvxXUAJ';

  /// Reads `/source/flags` when it has a non-empty delimited source, otherwise
  /// uses the entire input as a bare expression and replaces only the first
  /// match. Throws [RegexPatternProblem] for flags that cannot be honoured.
  static RegexPattern parse(String written) {
    final close = written.lastIndexOf('/');
    if (!written.startsWith('/') || close < 2) {
      return RegexPattern(source: written);
    }
    final source = written.substring(1, close);
    final suffix = written.substring(close + 1);
    if (suffix.isEmpty) return RegexPattern(source: source);

    // Never reinterpret a delimited expression as a bare one or drop a flag.
    final flags = <String>{};
    final duplicates = <String>{};
    for (final codePoint in suffix.runes) {
      final flag = String.fromCharCode(codePoint);
      if (!_supportedFlags.contains(flag) &&
          !_unsupportedFlags.contains(flag)) {
        throw RegexPatternProblem._(RegexPatternIssue.invalidFlags, flag);
      }
      if (!flags.add(flag)) duplicates.add(flag);
    }
    if (duplicates.isNotEmpty) {
      throw RegexPatternProblem._(
        RegexPatternIssue.duplicateFlags,
        duplicates.join(),
      );
    }
    final unsupported = flags.where(_unsupportedFlags.contains).join();
    if (unsupported.isNotEmpty) {
      throw RegexPatternProblem._(
        RegexPatternIssue.unsupportedFlags,
        unsupported,
      );
    }
    return RegexPattern(
      source: source,
      global: flags.contains('g'),
      ignoreCase: flags.contains('i'),
      multiLine: flags.contains('m'),
      dotAll: flags.contains('s'),
      unicode: flags.contains('u'),
    );
  }

  /// Compiles without matching. A syntax failure never exposes [source].
  RegExp compile() {
    try {
      return RegExp(
        source,
        caseSensitive: !ignoreCase,
        multiLine: multiLine,
        dotAll: dotAll,
        unicode: unicode,
      );
    } on FormatException {
      throw const RegexPatternProblem._(RegexPatternIssue.invalidSyntax);
    }
  }

  /// Checks flags without matching on text. Defer syntax checking when a
  /// conversation must still expand macros in the pattern.
  static RegexPatternProblem? diagnose(
    String written, {
    bool checkSyntax = true,
  }) {
    try {
      final pattern = parse(written);
      if (checkSyntax) pattern.compile();
      return null;
    } on RegexPatternProblem catch (problem) {
      return problem;
    }
  }

  /// Whether [written] can be used as a pattern at all.
  static bool isValid(String written) =>
      written.isNotEmpty && diagnose(written) == null;
}

final _special = RegExp(r'[.^$*+?{}\[\]\\\/|()]');

/// [text] as a pattern that matches exactly that text.
String escapeForRegex(String text) => text
    .replaceAllMapped(_special, (match) => '\\${match[0]}')
    .replaceAll('\n', r'\n')
    .replaceAll('\r', r'\r')
    .replaceAll('\t', r'\t')
    .replaceAll('\v', r'\v')
    .replaceAll('\f', r'\f')
    .replaceAll('\u0000', r'\0');
