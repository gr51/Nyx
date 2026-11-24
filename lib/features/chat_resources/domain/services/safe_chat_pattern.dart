// 严格解析并确定性执行定长聊天替换规则，拒绝回溯语法与超限输入。
/// A deliberately small, fixed-width pattern language, not a RegExp wrapper.
///
/// Supported atoms are literals, `.`, positive character classes/ranges,
/// `\d`, and `\s`. Regex punctuation can be escaped to make it literal.
/// Only exact repetition `{1}` through `{8}` is supported. `^` and `$` may
/// appear only at the start and end and refer to absolute input boundaries.
/// Matching uses UTF-16 code units, is case-sensitive and non-overlapping.
/// Replacement text is always literal, including dollar signs and backslashes.
///
/// There are no groups, alternatives, lookarounds, backreferences, flags,
/// variable-width quantifiers, zero-width patterns or backtracking execution.
final class SafeChatPattern {
  SafeChatPattern._(List<_PatternAtom> atoms, this._start, this._end)
    : _atoms = List.unmodifiable(atoms);

  static const int maxPatternLength = 64;
  static const int maxWidth = 64;
  static const int maxRepeat = 8;
  static const int maxMessageLength = 4096;
  static const int maxReplacementLength = 4096;
  static const int maxResultLength = 4096;

  final List<_PatternAtom> _atoms;
  final bool _start;
  final bool _end;

  /// Throws [FormatException] before evaluation for unsupported syntax/limits.
  static SafeChatPattern compile(String pattern) =>
      _PatternParser(pattern).parse();

  /// Returns a new string or throws [FormatException]; never modifies input.
  String replace(String input, String replacement) {
    if (input.length > maxMessageLength ||
        replacement.length > maxReplacementLength) {
      throw const SafeChatPatternLimitException(
        'Chat replacement input exceeds its limit',
      );
    }
    final output = StringBuffer();
    var outputLength = 0;
    var offset = 0;
    while (offset < input.length) {
      if (_matchesAt(input, offset)) {
        outputLength += replacement.length;
        if (outputLength > maxResultLength) {
          throw const SafeChatPatternLimitException(
            'Chat replacement result exceeds its limit',
          );
        }
        output.write(replacement);
        offset += _atoms.length;
      } else {
        outputLength++;
        if (outputLength > maxResultLength) {
          throw const SafeChatPatternLimitException(
            'Chat replacement result exceeds its limit',
          );
        }
        output.write(input.substring(offset, offset + 1));
        offset++;
      }
    }
    return output.toString();
  }

  bool _matchesAt(String input, int offset) {
    final stop = offset + _atoms.length;
    if (stop > input.length ||
        (_start && offset != 0) ||
        (_end && stop != input.length)) {
      return false;
    }
    for (var index = 0; index < _atoms.length; index++) {
      if (!_atoms[index].matches(input.codeUnitAt(offset + index))) {
        return false;
      }
    }
    return true;
  }
}

/// Distinguishes a size overrun while remaining compatible with FormatException.
final class SafeChatPatternLimitException extends FormatException {
  const SafeChatPatternLimitException(super.message);
}

final class _PatternParser {
  _PatternParser(this.pattern);

  final String pattern;
  int offset = 0;

  SafeChatPattern parse() {
    if (pattern.isEmpty) {
      throw const FormatException('Chat pattern must not be empty');
    }
    if (pattern.length > SafeChatPattern.maxPatternLength) {
      throw const SafeChatPatternLimitException(
        'Chat pattern length exceeds its limit',
      );
    }
    var start = false;
    var end = false;
    if (_peek == 0x5e) {
      start = true;
      offset++;
    }
    final atoms = <_PatternAtom>[];
    while (offset < pattern.length) {
      if (_peek == 0x24 && offset == pattern.length - 1) {
        end = true;
        offset++;
        break;
      }
      final atom = _readAtom();
      var repeat = 1;
      if (_peek == 0x7b) {
        offset++;
        // A single digit and closing brace exclude ranges, leading zeroes,
        // missing bounds and all variable-width repetition at parse time.
        final digit = _take();
        if (digit < 0x31 || digit > 0x38 || _take() != 0x7d) _invalid();
        repeat = digit - 0x30;
      }
      if (atoms.length + repeat > SafeChatPattern.maxWidth) {
        throw const SafeChatPatternLimitException(
          'Chat pattern width exceeds its limit',
        );
      }
      for (var count = 0; count < repeat; count++) {
        atoms.add(atom);
      }
    }
    if (atoms.isEmpty) _invalid();
    return SafeChatPattern._(atoms, start, end);
  }

  _PatternAtom _readAtom() {
    final unit = _take();
    if (unit < 0) _invalid();
    if (unit == 0x5c) return _readEscape();
    if (unit == 0x2e) return const _DotAtom();
    if (unit == 0x5b) return _readClass();
    if (_isSyntax(unit)) _invalid();
    return _LiteralAtom(unit);
  }

  _PatternAtom _readEscape() {
    final unit = _take();
    if (unit == 0x64) return const _DigitAtom();
    if (unit == 0x73) return const _SpaceAtom();
    if (unit == 0x5c || unit == 0x2d || unit == 0x2f || _isSyntax(unit)) {
      return _LiteralAtom(unit);
    }
    _invalid();
  }

  _PatternAtom _readClass() {
    final members = <_PatternAtom>[];
    while (offset < pattern.length && _peek != 0x5d) {
      final first = _readClassMember();
      if (_peek == 0x2d) {
        offset++;
        final last = _readClassMember();
        if (first is! _LiteralAtom || last is! _LiteralAtom) _invalid();
        if (last.unit < first.unit) _invalid();
        members.add(_RangeAtom(first.unit, last.unit));
      } else {
        members.add(first);
      }
    }
    if (members.isEmpty || _take() != 0x5d) _invalid();
    return _ClassAtom(members);
  }

  _PatternAtom _readClassMember() {
    final unit = _take();
    if (unit < 0 ||
        unit == 0x5d ||
        unit == 0x5b ||
        unit == 0x5e ||
        unit == 0x2d) {
      _invalid();
    }
    if (unit == 0x5c) return _readEscape();
    return _LiteralAtom(unit);
  }

  int get _peek => offset < pattern.length ? pattern.codeUnitAt(offset) : -1;

  int _take() {
    if (offset >= pattern.length) return -1;
    return pattern.codeUnitAt(offset++);
  }

  static bool _isSyntax(int unit) => switch (unit) {
    0x2e ||
    0x5e ||
    0x24 ||
    0x5b ||
    0x5d ||
    0x7b ||
    0x7d ||
    0x3f ||
    0x2a ||
    0x2b ||
    0x28 ||
    0x29 ||
    0x7c => true,
    _ => false,
  };

  Never _invalid() =>
      throw const FormatException('Unsupported chat pattern syntax');
}

sealed class _PatternAtom {
  const _PatternAtom();

  bool matches(int unit);
}

final class _LiteralAtom extends _PatternAtom {
  const _LiteralAtom(this.unit);

  final int unit;

  @override
  bool matches(int candidate) => unit == candidate;
}

final class _RangeAtom extends _PatternAtom {
  const _RangeAtom(this.first, this.last);

  final int first;
  final int last;

  @override
  bool matches(int unit) => unit >= first && unit <= last;
}

final class _ClassAtom extends _PatternAtom {
  _ClassAtom(List<_PatternAtom> members) : members = List.unmodifiable(members);

  final List<_PatternAtom> members;

  @override
  bool matches(int unit) {
    for (final member in members) {
      if (member.matches(unit)) return true;
    }
    return false;
  }
}

final class _DotAtom extends _PatternAtom {
  const _DotAtom();

  @override
  bool matches(int unit) =>
      unit != 0x0a && unit != 0x0d && unit != 0x2028 && unit != 0x2029;
}

final class _DigitAtom extends _PatternAtom {
  const _DigitAtom();

  @override
  bool matches(int unit) => unit >= 0x30 && unit <= 0x39;
}

final class _SpaceAtom extends _PatternAtom {
  const _SpaceAtom();

  @override
  bool matches(int unit) =>
      (unit >= 0x09 && unit <= 0x0d) ||
      unit == 0x20 ||
      unit == 0xa0 ||
      unit == 0x1680 ||
      (unit >= 0x2000 && unit <= 0x200a) ||
      unit == 0x2028 ||
      unit == 0x2029 ||
      unit == 0x202f ||
      unit == 0x205f ||
      unit == 0x3000 ||
      unit == 0xfeff;
}
