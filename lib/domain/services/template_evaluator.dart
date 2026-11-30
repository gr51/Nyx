// 以有限语法和精确字节预算安全求值酒馆 EJS 子集，任何错误都回退原始模板。
import 'dart:convert';

/// A deliberately small, non-executing EJS-like template evaluator.
///
/// Only conditionals, scalar interpolation, variables, literals, comparisons,
/// logical operators, and `getvar(...)` are accepted. The parser builds an AST
/// with a shared node and nesting budget, then renders only the selected branch
/// into an output buffer whose UTF-8 size is checked as it grows.
final class TemplateEvaluator {
  const TemplateEvaluator({
    this.maxNodes = 4096,
    this.maxNesting = 32,
    this.maxOutputBytes = 256 * 1024,
    this.maxInputBytes = 512 * 1024,
  });

  final int maxNodes;
  final int maxNesting;
  final int maxOutputBytes;
  final int maxInputBytes;

  String evaluate(String source, Map<String, Object?> variables) {
    if (maxNodes <= 0 ||
        maxNesting <= 0 ||
        maxOutputBytes <= 0 ||
        maxInputBytes <= 0 ||
        source.length > maxInputBytes) {
      return source;
    }
    try {
      if (utf8.encode(source).length > maxInputBytes) {
        return source;
      }
      _validateVariables(variables);
      final parser = _TemplateParser(
        source: source,
        maxNodes: maxNodes,
        maxNesting: maxNesting.clamp(1, 64),
      );
      final nodes = parser.parse();
      final output = _BoundedOutput(maxOutputBytes);
      for (final node in nodes) {
        node.render(output, variables);
      }
      return output.toString();
    } on Object {
      return source;
    }
  }

  static void _validateVariables(Map<String, Object?> variables) {
    if (variables.length > 4096) {
      throw const FormatException('Variable count limit');
    }
    var bytes = 0;
    for (final entry in variables.entries) {
      _checkVariableKey(entry.key);
      final value = entry.value;
      if (!(value == null ||
          value is bool ||
          value is int ||
          value is String ||
          (value is double && value.isFinite))) {
        throw const FormatException('Unsupported variable value');
      }
      if (value is String && value.length > 512 * 1024) {
        throw const FormatException('Variable value too large');
      }
      bytes += utf8.encode(entry.key).length;
      if (value is String) bytes += utf8.encode(value).length;
      if (bytes > 512 * 1024) {
        throw const FormatException('Variable byte limit');
      }
    }
  }
}

final class _BoundedOutput {
  _BoundedOutput(this.maxBytes);

  final int maxBytes;
  final StringBuffer _buffer = StringBuffer();
  int bytes = 0;

  void append(String value, {bool escape = false}) {
    final rendered = escape ? _escape(value) : value;
    if (rendered.length > maxBytes - bytes) {
      throw const FormatException('Output limit');
    }
    final encodedLength = utf8.encode(rendered).length;
    if (encodedLength > maxBytes - bytes) {
      throw const FormatException('Output limit');
    }
    _buffer.write(rendered);
    bytes += encodedLength;
  }

  @override
  String toString() => _buffer.toString();

  static String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}

sealed class _TemplateNode {
  const _TemplateNode();
  void render(_BoundedOutput output, Map<String, Object?> variables);
}

final class _TextNode extends _TemplateNode {
  const _TextNode(this.text);
  final String text;

  @override
  void render(_BoundedOutput output, Map<String, Object?> variables) {
    output.append(text);
  }
}

final class _OutputNode extends _TemplateNode {
  const _OutputNode(this.value, {required this.escaped});
  final _Expression value;
  final bool escaped;

  @override
  void render(_BoundedOutput output, Map<String, Object?> variables) {
    output.append(_stringify(value.evaluateUsing(variables)), escape: escaped);
  }
}

final class _IfBranch {
  const _IfBranch(this.condition, this.body);
  final _Expression? condition;
  final List<_TemplateNode> body;
}

final class _IfNode extends _TemplateNode {
  const _IfNode(this.branches);
  final List<_IfBranch> branches;

  @override
  void render(_BoundedOutput output, Map<String, Object?> variables) {
    for (final branch in branches) {
      if (branch.condition == null ||
          _truthy(branch.condition!.evaluateUsing(variables))) {
        for (final node in branch.body) {
          node.render(output, variables);
        }
        return;
      }
    }
  }
}

final class _TemplateParser {
  _TemplateParser({
    required this.source,
    required this.maxNodes,
    required this.maxNesting,
  });

  final String source;
  final int maxNodes;
  final int maxNesting;
  int _cursor = 0;
  int _nodes = 0;

  List<_TemplateNode> parse() {
    final result = _sequence(nesting: 0, insideIf: false);
    if (result.stop != null) {
      throw const FormatException('Unexpected conditional terminator');
    }
    if (_cursor != source.length) {
      throw const FormatException('Trailing template input');
    }
    return List.unmodifiable(result.nodes);
  }

  _SequenceResult _sequence({required int nesting, required bool insideIf}) {
    if (nesting > maxNesting) {
      throw const FormatException('Nesting limit');
    }
    final result = <_TemplateNode>[];
    while (_cursor < source.length) {
      final open = source.indexOf('<%', _cursor);
      if (open < 0) {
        _addText(result, source.substring(_cursor));
        _cursor = source.length;
        return _SequenceResult(result, null);
      }
      _addText(result, source.substring(_cursor, open));
      final close = source.indexOf('%>', open + 2);
      if (close < 0) {
        throw const FormatException('Unterminated tag');
      }
      final raw = source.substring(open + 2, close).trim();
      _cursor = close + 2;
      _tick();
      final stop = _stop(raw);
      if (stop != null) {
        if (!insideIf) {
          throw const FormatException('Conditional terminator outside if');
        }
        return _SequenceResult(result, stop);
      }
      if (raw.startsWith('=')) {
        result.add(
          _OutputNode(_expression(raw.substring(1).trim()), escaped: true),
        );
      } else if (raw.startsWith('-')) {
        result.add(
          _OutputNode(_expression(raw.substring(1).trim()), escaped: false),
        );
      } else if (raw.startsWith('if')) {
        result.add(_if(raw, nesting: nesting + 1));
      } else {
        throw const FormatException('Unsupported template statement');
      }
    }
    return _SequenceResult(result, null);
  }

  _IfNode _if(String opening, {required int nesting}) {
    if (nesting > maxNesting) {
      throw const FormatException('Nesting limit');
    }
    final branches = <_IfBranch>[];
    var condition = _expression(_ifCondition(opening));
    while (true) {
      final body = _sequence(nesting: nesting, insideIf: true);
      final stop = body.stop;
      if (stop == null) {
        throw const FormatException('Unclosed if');
      }
      branches.add(_IfBranch(condition, List.unmodifiable(body.nodes)));
      if (stop.kind == _StopKind.end) {
        break;
      }
      if (stop.kind == _StopKind.elseIf) {
        condition = _expression(_elseIfCondition(stop.raw));
        continue;
      }
      final otherwise = _sequence(nesting: nesting, insideIf: true);
      branches.add(_IfBranch(null, List.unmodifiable(otherwise.nodes)));
      if (otherwise.stop?.kind != _StopKind.end) {
        throw const FormatException('Unclosed else');
      }
      break;
    }
    return _IfNode(List.unmodifiable(branches));
  }

  void _addText(List<_TemplateNode> nodes, String text) {
    if (text.isEmpty) {
      return;
    }
    _tick();
    nodes.add(_TextNode(text));
  }

  _Expression _expression(String input) =>
      _Expression(input, maxDepth: maxNesting, onToken: _tick);

  void _tick() {
    if (++_nodes > maxNodes) {
      throw const FormatException('Node limit');
    }
  }

  static String _ifCondition(String raw) =>
      _conditionBetween(raw, expectPrefix: 'if');

  static String _elseIfCondition(String raw) {
    final trimmed = raw.startsWith('}') ? raw.substring(1).trimLeft() : raw;
    if (!trimmed.startsWith('else if')) {
      throw const FormatException('Invalid else-if');
    }
    return _conditionBetween(trimmed, expectPrefix: 'else if');
  }

  static String _conditionBetween(String raw, {required String expectPrefix}) {
    var statement = raw.trim();
    if (!statement.startsWith(expectPrefix)) {
      throw const FormatException('Invalid condition');
    }
    statement = statement.substring(expectPrefix.length).trim();
    if (!statement.endsWith('{')) {
      throw const FormatException('Missing condition brace');
    }
    statement = statement.substring(0, statement.length - 1).trim();
    if (!(statement.startsWith('(') && statement.endsWith(')'))) {
      throw const FormatException('Invalid condition parentheses');
    }
    final condition = statement.substring(1, statement.length - 1).trim();
    if (condition.isEmpty) {
      throw const FormatException('Empty condition');
    }
    return condition;
  }

  static _Stop? _stop(String raw) {
    if (raw == '}') {
      return const _Stop(_StopKind.end, '}');
    }
    if (raw == '} else {') {
      return const _Stop(_StopKind.elseBranch, '} else {');
    }
    if (raw.startsWith('} else if') && raw.endsWith('{')) {
      final condition = _elseIfCondition(raw);
      if (condition.isNotEmpty) {
        return _Stop(_StopKind.elseIf, raw);
      }
    }
    return null;
  }
}

final class _SequenceResult {
  const _SequenceResult(this.nodes, this.stop);
  final List<_TemplateNode> nodes;
  final _Stop? stop;
}

enum _StopKind { end, elseIf, elseBranch }

final class _Stop {
  const _Stop(this.kind, this.raw);
  final _StopKind kind;
  final String raw;
}

final class _Expression {
  _Expression(
    String input, {
    required int maxDepth,
    required void Function() onToken,
  }) : _tokens = _ExpressionLexer(
         input,
         maxDepth: maxDepth,
         onToken: onToken,
       ).scan(),
       _maxDepth = maxDepth {
    // 未选中的模板分支也必须通过完整语法校验。
    _parseUsing(null);
  }

  final List<_Token> _tokens;
  final int _maxDepth;
  // 每个逻辑运算符至多记录一个右式边界，数量受已有 token 预算约束。
  final Map<int, int> _logicalRightEnds = {};
  int _index = 0;

  Object? evaluateUsing(Map<String, Object?> variables) => _parseUsing(variables);

  Object? _parseUsing(Map<String, Object?>? variables) {
    _index = 0;
    final value = _or(0, variables);
    if (_index != _tokens.length) {
      throw const FormatException('Trailing expression input');
    }
    return value;
  }

  // 变量表为 null 时完整校验语法并记录边界；运行时只求值选中的右式。
  Object? _or(int depth, Map<String, Object?>? variables) {
    _checkDepth(depth);
    var value = _and(depth + 1, variables);
    while (_take(_TokenKind.or)) {
      final rightStart = _index;
      if (variables == null) {
        _and(depth + 1, null);
        _logicalRightEnds[rightStart] = _index;
      } else if (_truthy(value)) {
        _index = _logicalRightEnds[rightStart]!;
      } else {
        value = _and(depth + 1, variables);
      }
    }
    return value;
  }

  Object? _and(int depth, Map<String, Object?>? variables) {
    _checkDepth(depth);
    var value = _compare(depth + 1, variables);
    while (_take(_TokenKind.and)) {
      final rightStart = _index;
      if (variables == null) {
        _compare(depth + 1, null);
        _logicalRightEnds[rightStart] = _index;
      } else if (!_truthy(value)) {
        _index = _logicalRightEnds[rightStart]!;
      } else {
        value = _compare(depth + 1, variables);
      }
    }
    return value;
  }

  Object? _compare(int depth, Map<String, Object?>? variables) {
    // 关系运算先于相等运算；两层循环只表示优先级，不增加表达式嵌套。
    var left = _relation(depth, variables);
    while (_index < _tokens.length && _tokens[_index].isEquality) {
      final operator = _tokens[_index++].kind;
      final right = _relation(depth, variables);
      if (variables == null) continue;
      left = switch (operator) {
        _TokenKind.strictEqual => _strictEqual(left, right),
        _TokenKind.strictNotEqual => !_strictEqual(left, right),
        _TokenKind.equal => _looseEqual(left, right),
        _TokenKind.notEqual => !_looseEqual(left, right),
        _ => throw const FormatException('Invalid equality'),
      };
    }
    return left;
  }

  Object? _relation(int depth, Map<String, Object?>? variables) {
    var left = _unary(depth + 1, variables);
    while (_index < _tokens.length && _tokens[_index].isRelational) {
      final operator = _tokens[_index++].kind;
      final right = _unary(depth + 1, variables);
      if (variables == null) continue;
      left = switch (operator) {
        _TokenKind.greater => _relational(left, right, (a, b) => a > b),
        _TokenKind.less => _relational(left, right, (a, b) => a < b),
        _TokenKind.greaterEqual => _relational(left, right, (a, b) => a >= b),
        _TokenKind.lessEqual => _relational(left, right, (a, b) => a <= b),
        _ => throw const FormatException('Invalid relation'),
      };
    }
    return left;
  }

  Object? _unary(int depth, Map<String, Object?>? variables) {
    _checkDepth(depth);
    if (_take(_TokenKind.not)) {
      final value = _unary(depth + 1, variables);
      return variables == null ? null : !_truthy(value);
    }
    return _primary(depth + 1, variables);
  }

  Object? _primary(int depth, Map<String, Object?>? variables) {
    _checkDepth(depth);
    if (_take(_TokenKind.leftParen)) {
      final value = _or(depth + 1, variables);
      if (!_take(_TokenKind.rightParen)) {
        throw const FormatException('Missing closing parenthesis');
      }
      return value;
    }
    if (_index >= _tokens.length) {
      throw const FormatException('Missing expression value');
    }
    final token = _tokens[_index++];
    if (token.kind == _TokenKind.literal) {
      return variables == null ? null : token.value;
    }
    if (token.kind != _TokenKind.identifier) {
      throw const FormatException('Unexpected expression token');
    }
    if (token.text == 'getvar') {
      if (!_take(_TokenKind.leftParen)) {
        throw const FormatException('Invalid getvar');
      }
      if (_index >= _tokens.length ||
          _tokens[_index].kind != _TokenKind.literal ||
          _tokens[_index].value is! String) {
        throw const FormatException('Invalid getvar key');
      }
      final key = _tokens[_index++].value! as String;
      _checkKey(key);
      if (!_take(_TokenKind.rightParen)) {
        throw const FormatException('Invalid getvar closing');
      }
      return variables?[key];
    }
    _checkKey(token.text);
    return variables?[token.text];
  }

  bool _take(_TokenKind kind) {
    if (_index < _tokens.length && _tokens[_index].kind == kind) {
      _index++;
      return true;
    }
    return false;
  }

  void _checkDepth(int depth) {
    if (depth > _maxDepth) {
      throw const FormatException('Expression nesting limit');
    }
  }

  static bool _strictEqual(Object? left, Object? right) {
    if (left is num && right is num) {
      return left == right;
    }
    return left.runtimeType == right.runtimeType && left == right;
  }

  static bool _looseEqual(Object? left, Object? right) {
    if (left == null || right == null) {
      return left == null && right == null;
    }
    if (left is num && right is num) {
      return left == right;
    }
    if (left is bool) {
      return _looseEqual(left ? 1 : 0, right);
    }
    if (right is bool) {
      return _looseEqual(left, right ? 1 : 0);
    }
    if (left is String && right is num) {
      return _asNumber(left) == right;
    }
    if (left is num && right is String) {
      return left == _asNumber(right);
    }
    return left.runtimeType == right.runtimeType && left == right;
  }

  static bool _relational(
    Object? left,
    Object? right,
    bool Function(num left, num right) compare,
  ) {
    if (left is String && right is String) {
      return compare(_compareStrings(left, right), 0);
    }
    final leftNumber = _asNumber(left);
    final rightNumber = _asNumber(right);
    if (leftNumber == null || rightNumber == null) {
      return false;
    }
    return compare(leftNumber, rightNumber);
  }

  // 与 EJS 的 JavaScript 字符串关系运算一致，按 UTF-16 码元逐个排序。
  static int _compareStrings(String left, String right) {
    final commonLength = left.length < right.length ? left.length : right.length;
    for (var index = 0; index < commonLength; index++) {
      final difference = left.codeUnitAt(index) - right.codeUnitAt(index);
      if (difference != 0) return difference;
    }
    return left.length - right.length;
  }

  static const _numberWhitespaceCharacters =
      r'\x09-\x0d\x20   - '
      r'    　﻿';
  static final _numberWhitespace = RegExp(
    '^[$_numberWhitespaceCharacters]+|[$_numberWhitespaceCharacters]+\$',
  );
  static final _decimalNumber = RegExp(
    r'^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$',
  );
  static final _radixNumber = RegExp(
    r'^0(?:[xX][0-9a-fA-F]+|[oO][0-7]+|[bB][01]+)$',
  );

  // 只转换已接纳的标量，非法数字字符串保持 NaN 比较语义。
  static double? _asNumber(Object? value) {
    if (value == null) return 0.0;
    if (value is bool) return value ? 1.0 : 0.0;
    if (value is num) return value.toDouble();
    if (value is! String) return null;
    final text = value.replaceAll(_numberWhitespace, '');
    if (text.isEmpty) return 0.0;
    if (text == 'Infinity' || text == '+Infinity') return double.infinity;
    if (text == '-Infinity') return double.negativeInfinity;
    if (_decimalNumber.hasMatch(text)) return double.tryParse(text);
    if (!_radixNumber.hasMatch(text)) return null;
    final (radix, bitsPerDigit) = switch (text[1].toLowerCase()) {
      'x' => (16, 4),
      'o' => (8, 3),
      _ => (2, 1),
    };
    var start = 2;
    while (start < text.length && text.codeUnitAt(start) == 0x30) {
      start++;
    }
    if (start == text.length) return 0.0;
    // 超出双精度范围直接饱和，避免按输入长度创建超大整数。
    if ((text.length - start - 1) * bitsPerDigit >= 1024) {
      return double.infinity;
    }
    return BigInt.parse(text.substring(start), radix: radix).toDouble();
  }
}

enum _TokenKind {
  identifier,
  literal,
  leftParen,
  rightParen,
  strictEqual,
  strictNotEqual,
  equal,
  notEqual,
  greater,
  less,
  greaterEqual,
  lessEqual,
  and,
  or,
  not,
}

final class _Token {
  const _Token(this.kind, this.text, [this.value]);
  final _TokenKind kind;
  final String text;
  final Object? value;

  bool get isEquality => switch (kind) {
    _TokenKind.strictEqual ||
    _TokenKind.strictNotEqual ||
    _TokenKind.equal ||
    _TokenKind.notEqual => true,
    _ => false,
  };

  bool get isRelational => switch (kind) {
    _TokenKind.greater ||
    _TokenKind.less ||
    _TokenKind.greaterEqual ||
    _TokenKind.lessEqual => true,
    _ => false,
  };
}

final class _ExpressionLexer {
  _ExpressionLexer(
    this.source, {
    required this.maxDepth,
    required this.onToken,
  });

  final String source;
  final int maxDepth;
  final void Function() onToken;
  int _cursor = 0;

  List<_Token> scan() {
    final result = <_Token>[];
    while (_cursor < source.length) {
      if (_isWhitespace(source.codeUnitAt(_cursor))) {
        _cursor++;
        continue;
      }
      final token = _next();
      result.add(token);
      onToken();
      if (result.length > maxDepth * maxDepth) {
        throw const FormatException('Expression token limit');
      }
    }
    if (result.isEmpty) {
      throw const FormatException('Empty expression');
    }
    return List.unmodifiable(result);
  }

  _Token _next() {
    if (_starts('===')) {
      _cursor += 3;
      return const _Token(_TokenKind.strictEqual, '===');
    }
    if (_starts('!==')) {
      _cursor += 3;
      return const _Token(_TokenKind.strictNotEqual, '!==');
    }
    if (_starts('==')) {
      _cursor += 2;
      return const _Token(_TokenKind.equal, '==');
    }
    if (_starts('!=')) {
      _cursor += 2;
      return const _Token(_TokenKind.notEqual, '!=');
    }
    if (_starts('>=')) {
      _cursor += 2;
      return const _Token(_TokenKind.greaterEqual, '>=');
    }
    if (_starts('<=')) {
      _cursor += 2;
      return const _Token(_TokenKind.lessEqual, '<=');
    }
    if (_starts('&&')) {
      _cursor += 2;
      return const _Token(_TokenKind.and, '&&');
    }
    if (_starts('||')) {
      _cursor += 2;
      return const _Token(_TokenKind.or, '||');
    }
    final code = source.codeUnitAt(_cursor);
    if (code == 0x28) {
      _cursor++;
      return const _Token(_TokenKind.leftParen, '(');
    }
    if (code == 0x29) {
      _cursor++;
      return const _Token(_TokenKind.rightParen, ')');
    }
    if (code == 0x3e) {
      _cursor++;
      return const _Token(_TokenKind.greater, '>');
    }
    if (code == 0x3c) {
      _cursor++;
      return const _Token(_TokenKind.less, '<');
    }
    if (code == 0x21) {
      _cursor++;
      return const _Token(_TokenKind.not, '!');
    }
    if (code == 0x27 || code == 0x22) {
      final decoded = _readString(source, _cursor, allowSingle: true);
      _cursor = decoded.next;
      return _Token(_TokenKind.literal, decoded.value, decoded.value);
    }
    if (_isIdentifierStart(code)) {
      final start = _cursor++;
      while (_cursor < source.length &&
          _isIdentifierPart(source.codeUnitAt(_cursor))) {
        _cursor++;
      }
      final text = source.substring(start, _cursor);
      return switch (text) {
        'true' => const _Token(_TokenKind.literal, 'true', true),
        'false' => const _Token(_TokenKind.literal, 'false', false),
        'null' => const _Token(_TokenKind.literal, 'null', null),
        _ => _Token(_TokenKind.identifier, text),
      };
    }
    if (code == 0x2d || _isDigit(code)) {
      final number = _readNumber(source, _cursor);
      _cursor = number.next;
      return _Token(_TokenKind.literal, number.text, number.value);
    }
    throw const FormatException('Invalid expression character');
  }

  bool _starts(String value) {
    if (_cursor + value.length > source.length) {
      return false;
    }
    return source.substring(_cursor, _cursor + value.length) == value;
  }
}

final class _StringRead {
  const _StringRead(this.value, this.next);
  final String value;
  final int next;
}

final class _NumberRead {
  const _NumberRead(this.text, this.value, this.next);
  final String text;
  final num value;
  final int next;
}

_StringRead _readString(String source, int start, {required bool allowSingle}) {
  final quote = source[start];
  if (quote != '"' && !(allowSingle && quote == "'")) {
    throw const FormatException('Invalid string quote');
  }
  final value = StringBuffer();
  var cursor = start + 1;
  while (cursor < source.length) {
    final code = source.codeUnitAt(cursor++);
    if (code == quote.codeUnitAt(0)) {
      return _StringRead(value.toString(), cursor);
    }
    if (code < 0x20) {
      throw const FormatException('Control character in string');
    }
    if (code != 0x5c) {
      value.writeCharCode(code);
      continue;
    }
    if (cursor >= source.length) {
      throw const FormatException('Unterminated escape');
    }
    final escaped = source[cursor++];
    switch (escaped) {
      case '"':
        value.write('"');
        break;
      case "'":
        value.write("'");
        break;
      case r'\':
        value.write(r'\');
        break;
      case '/':
        value.write('/');
        break;
      case 'b':
        value.write('\b');
        break;
      case 'f':
        value.write('\f');
        break;
      case 'n':
        value.write('\n');
        break;
      case 'r':
        value.write('\r');
        break;
      case 't':
        value.write('\t');
        break;
      case 'u':
        final first = _readHex4(source, cursor);
        cursor += 4;
        var codeUnit = first;
        if (first >= 0xd800 &&
            first <= 0xdbff &&
            cursor + 6 <= source.length &&
            source.substring(cursor, cursor + 2) == r'\u') {
          final second = _readHex4(source, cursor + 2);
          if (second >= 0xdc00 && second <= 0xdfff) {
            codeUnit = 0x10000 + ((first - 0xd800) << 10) + (second - 0xdc00);
            cursor += 6;
          }
        }
        value.writeCharCode(codeUnit);
        break;
      default:
        throw const FormatException('Unsupported string escape');
    }
  }
  throw const FormatException('Unterminated string');
}

_NumberRead _readNumber(String source, int start) {
  var cursor = start;
  if (source[cursor] == '-') {
    cursor++;
    if (cursor == source.length) {
      throw const FormatException('Invalid number');
    }
  }
  var digits = 0;
  while (cursor < source.length && _isDigit(source.codeUnitAt(cursor))) {
    cursor++;
    digits++;
  }
  if (cursor < source.length && source[cursor] == '.') {
    cursor++;
    while (cursor < source.length && _isDigit(source.codeUnitAt(cursor))) {
      cursor++;
      digits++;
    }
  }
  if (digits == 0) {
    throw const FormatException('Invalid number');
  }
  if (cursor < source.length &&
      (source[cursor] == 'e' || source[cursor] == 'E')) {
    cursor++;
    if (cursor < source.length &&
        (source[cursor] == '+' || source[cursor] == '-')) {
      cursor++;
    }
    final exponentStart = cursor;
    while (cursor < source.length && _isDigit(source.codeUnitAt(cursor))) {
      cursor++;
    }
    if (cursor == exponentStart) {
      throw const FormatException('Invalid exponent');
    }
  }
  final text = source.substring(start, cursor);
  final value = num.tryParse(text);
  if (value == null || !value.isFinite) {
    throw const FormatException('Invalid number');
  }
  if (cursor < source.length) {
    final next = source.codeUnitAt(cursor);
    if (_isIdentifierPart(next) || next == 0x2e) {
      throw const FormatException('Invalid number suffix');
    }
  }
  return _NumberRead(text, value, cursor);
}

int _readHex4(String source, int start) {
  if (start + 4 > source.length) {
    throw const FormatException('Invalid unicode escape');
  }
  var value = 0;
  for (var index = start; index < start + 4; index++) {
    final code = source.codeUnitAt(index);
    final digit = switch (code) {
      >= 0x30 && <= 0x39 => code - 0x30,
      >= 0x41 && <= 0x46 => code - 0x41 + 10,
      >= 0x61 && <= 0x66 => code - 0x61 + 10,
      _ => -1,
    };
    if (digit < 0) {
      throw const FormatException('Invalid unicode escape');
    }
    value = (value << 4) | digit;
  }
  return value;
}

bool _isIdentifierStart(int code) =>
    code == 0x24 ||
    code == 0x5f ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a);

bool _isIdentifierPart(int code) => _isIdentifierStart(code) || _isDigit(code);

bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isWhitespace(int code) =>
    code == 0x20 || code == 0x09 || code == 0x0a || code == 0x0d;

String _stringify(Object? value) => value == null ? '' : '$value';

bool _truthy(Object? value) {
  if (value == null || value == false || value == '') {
    return false;
  }
  if (value is num) {
    return value != 0 && !(value is double && !value.isFinite);
  }
  return true;
}

void _checkVariableKey(String key) {
  if (key.isEmpty ||
      key.length > 256 ||
      key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw const FormatException('Invalid variable key');
  }
  _checkKey(key);
}

void _checkKey(String key) {
  if (const {'__proto__', 'constructor', 'prototype'}.contains(key)) {
    throw const FormatException('Unsafe variable key');
  }
}
