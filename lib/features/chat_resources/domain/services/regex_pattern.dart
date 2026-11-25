// 解读正则规则的查找式：写成 /表达式/标志 时拆出标志，否则整段当作表达式。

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

  /// Flags JavaScript or other engines know and this one cannot honour.
  static const _foreignFlags = 'yvxXUAJ';

  /// Reads [written] the way SillyTavern does: `/source/flags` when it has
  /// that shape, and otherwise all of it as the source, replacing the first
  /// match only. Throws [FormatException] for flags that cannot be honoured.
  static RegexPattern parse(String written) {
    final close = written.lastIndexOf('/');
    if (!written.startsWith('/') || close < 2) {
      return RegexPattern(source: written);
    }
    final flags = written.substring(close + 1);
    final source = written.substring(1, close);
    if (flags.isEmpty) return RegexPattern(source: source);
    final letters = flags.split('');
    // Once slash-delimited, invalid flags must not silently turn the entire
    // expression (including its delimiters) into a different bare pattern.
    if (!letters.every('gmisud$_foreignFlags'.contains) ||
        letters.toSet().length != letters.length) {
      throw const FormatException('Invalid or duplicate pattern flag');
    }
    if (letters.any(_foreignFlags.contains)) {
      throw const FormatException('Unsupported pattern flag');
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

  /// Throws [FormatException] when [source] is not a valid expression.
  ///
  /// Compiling is cheap and safe anywhere; matching is not, see
  /// `RegexMatcher`.
  RegExp compile() => RegExp(
    source,
    caseSensitive: !ignoreCase,
    multiLine: multiLine,
    dotAll: dotAll,
    unicode: unicode,
  );

  /// Whether [written] can be used as a pattern at all.
  static bool isValid(String written) {
    try {
      parse(written).compile();
      return written.isNotEmpty;
    } on FormatException {
      return false;
    }
  }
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
