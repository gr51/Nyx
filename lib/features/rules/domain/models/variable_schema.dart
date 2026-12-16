// 定义规则引擎的变量类型、字段约束、默认值及派生表达式求值。

/// 支持的规则变量值类型。
enum VariableValueType { number, boolean, string, list, object }

/// 分离并冻结规则使用的 JSON 值，防止调用方修改已返回的快照。
Object? freezeRuleValue(Object? value, [int depth = 0]) {
  if (depth > 64) throw const FormatException('规则值嵌套过深');
  return switch (value) {
    null || String() || bool() => value,
    num value when value.isFinite => value,
    List items => List<Object?>.unmodifiable(
      items.map((item) => freezeRuleValue(item, depth + 1)),
    ),
    Map items => Map<String, Object?>.unmodifiable(
      items.map((key, item) {
        if (key is! String) {
          throw const FormatException('规则对象的键必须是字符串');
        }
        return MapEntry(key, freezeRuleValue(item, depth + 1));
      }),
    ),
    _ => throw const FormatException('规则值必须是有限的 JSON 值'),
  };
}

Map<String, Object?> freezeRuleValues(Map<String, Object?> values) =>
    freezeRuleValue(values) as Map<String, Object?>;

num? parseRuleNumber(Object? value) {
  final number = switch (value) {
    num n => n,
    String s => num.tryParse(s.trim()),
    _ => null,
  };
  return number != null && number.isFinite ? number : null;
}

const _unchanged = Object();

/// 单个变量字段的模式定义。
final class VariableFieldSchema {
  const VariableFieldSchema({
    required this.key,
    required this.label,
    required this.type,
    this.defaultValue,
    this.minValue,
    this.maxValue,
    this.derivedExpression,
    this.readOnly = false,
  });

  final String key;
  final String label;
  final VariableValueType type;
  final Object? defaultValue;
  final num? minValue;
  final num? maxValue;
  final String? derivedExpression;
  final bool readOnly;

  bool get isDerived =>
      derivedExpression != null && derivedExpression!.trim().isNotEmpty;

  /// 按字段类型规范化输入值，并在数值类型时应用上下界钳制。
  Object? normalizeValue(Object? raw) {
    return _normalize(raw) ?? _normalize(defaultValue);
  }

  bool acceptsValue(Object? value) =>
      value == null || _normalize(value) != null;

  bool get hasValidBounds =>
      (minValue == null && maxValue == null) ||
      (type == VariableValueType.number &&
          (minValue?.isFinite ?? true) &&
          (maxValue?.isFinite ?? true) &&
          (minValue == null || maxValue == null || minValue! <= maxValue!));

  Object? _normalize(Object? value) {
    return switch (type) {
      VariableValueType.number => switch (parseRuleNumber(value)) {
        final num parsed when hasValidBounds => _clampNum(
          parsed,
          minValue,
          maxValue,
        ),
        _ => null,
      },
      VariableValueType.boolean => switch (value) {
        bool flag => flag,
        num n when n.isFinite => n != 0,
        String text => switch (text.trim().toLowerCase()) {
          'true' || '1' => true,
          'false' || '0' => false,
          _ => null,
        },
        _ => null,
      },
      VariableValueType.string => switch (value) {
        String text => text,
        num n when n.isFinite => n.toString(),
        bool flag => flag.toString(),
        _ => null,
      },
      VariableValueType.list => value is List ? freezeRuleValue(value) : null,
      VariableValueType.object => value is Map ? freezeRuleValue(value) : null,
    };
  }

  static num _clampNum(num value, num? minVal, num? maxVal) {
    var result = value;
    if (minVal != null && result < minVal) result = minVal;
    if (maxVal != null && result > maxVal) result = maxVal;
    return result;
  }

  VariableFieldSchema copyWith({
    String? key,
    String? label,
    VariableValueType? type,
    Object? defaultValue = _unchanged,
    Object? minValue = _unchanged,
    Object? maxValue = _unchanged,
    Object? derivedExpression = _unchanged,
    bool? readOnly,
  }) => VariableFieldSchema(
    key: key ?? this.key,
    label: label ?? this.label,
    type: type ?? this.type,
    defaultValue: identical(defaultValue, _unchanged)
        ? this.defaultValue
        : defaultValue,
    minValue: identical(minValue, _unchanged)
        ? this.minValue
        : minValue as num?,
    maxValue: identical(maxValue, _unchanged)
        ? this.maxValue
        : maxValue as num?,
    derivedExpression: identical(derivedExpression, _unchanged)
        ? this.derivedExpression
        : derivedExpression as String?,
    readOnly: readOnly ?? this.readOnly,
  );
}

/// 一组版本化的变量模式集合，负责默认值填充、数值钳制与派生计算。
final class VariableSchemaSet {
  const VariableSchemaSet({
    required this.id,
    this.version = 1,
    this.fields = const [],
  });

  final String id;
  final int version;
  final List<VariableFieldSchema> fields;

  VariableFieldSchema? fieldByKey(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    return null;
  }

  void validate() {
    if (id.trim().isEmpty || version < 1) {
      throw const FormatException('变量模式标识或版本无效');
    }
    final keys = <String>{};
    for (final field in fields) {
      if (field.key.trim().isEmpty || !keys.add(field.key)) {
        throw FormatException('变量键为空或重复：${field.key}');
      }
      if (!field.hasValidBounds || !field.acceptsValue(field.defaultValue)) {
        throw FormatException('变量默认值或范围无效：${field.key}');
      }
      if (field.isDerived) {
        _DerivedExpressionEvaluator.evaluate(
          field.derivedExpression!,
          (_) => 1,
          validateOnly: true,
        );
      }
    }
    // 即使存在派生默认值，也拒绝无法排序的循环依赖。
    applyDefaultsAndClamp(const {}, rejectCycles: true);
  }

  /// 对变量映射应用默认值、上下界钳制以及派生字段求值。
  Map<String, Object?> applyDefaultsAndClamp(
    Map<String, Object?> input, {
    bool rejectCycles = false,
  }) {
    final result = Map<String, Object?>.from(input);
    final derived = <String, VariableFieldSchema>{};

    for (final field in fields) {
      if (field.isDerived) {
        derived[field.key] = field;
        result.remove(field.key);
        continue;
      }
      final normalized = field.normalizeValue(result[field.key]);
      if (normalized != null || result.containsKey(field.key)) {
        result[field.key] = normalized;
      }
    }

    final visiting = <String>{};
    final completed = <String>{};
    final cyclic = <String>{};

    Object? resolve(String path) {
      final parts = path.split('.');
      final base =
          derived.containsKey(path) ||
              (!derived.containsKey(parts.first) && result.containsKey(path))
          ? path
          : parts.first;
      final field = derived[base];
      if (field != null && !completed.contains(base)) {
        if (visiting.length >= 64 || !visiting.add(base)) {
          if (rejectCycles) throw FormatException('派生变量依赖循环或过深：$base');
          cyclic.addAll(visiting);
          return null;
        }
        Object? computed;
        try {
          computed = _DerivedExpressionEvaluator.evaluate(
            field.derivedExpression!,
            resolve,
          );
        } on _InvalidDerivedExpression {
          // 无法求值时仅使用声明的默认值，绝不保留输入的派生值。
        } finally {
          visiting.remove(base);
        }
        final normalized = field.normalizeValue(
          cyclic.contains(base) ? null : computed,
        );
        if (normalized != null) result[base] = normalized;
        completed.add(base);
      }
      if (base == path) return result[base];
      Object? value = result[base];
      for (final part in parts.skip(1)) {
        if (value is! Map) return null;
        value = value[part];
      }
      return value;
    }

    for (final key in derived.keys) {
      resolve(key);
    }
    return freezeRuleValues(result);
  }

  /// 重命名标识符引用，保留引号中的文本与函数名称。
  static String renameDerivedReferences(
    String expression,
    Map<String, String> renames,
  ) {
    return expression.replaceAllMapped(_expressionPart, (match) {
      final token = match[0]!;
      if (match[1] == null ||
          token == 'true' ||
          token == 'false' ||
          expression.substring(match.end).trimLeft().startsWith('(')) {
        return token;
      }
      return renameVariablePath(token, renames);
    });
  }

  /// 优先重命名最长的已声明路径，同时保留其下的对象字段。
  static String renameVariablePath(String path, Map<String, String> renames) {
    var prefix = path;
    while (true) {
      final replacement = renames[prefix];
      if (replacement != null) {
        return '$replacement${path.substring(prefix.length)}';
      }
      final dot = prefix.lastIndexOf('.');
      if (dot < 0) return path;
      prefix = prefix.substring(0, dot);
    }
  }

  static final _expressionPart = RegExp(
    r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|([A-Za-z_][A-Za-z0-9_.]*)''',
  );

  VariableSchemaSet copyWith({
    String? id,
    int? version,
    List<VariableFieldSchema>? fields,
  }) => VariableSchemaSet(
    id: id ?? this.id,
    version: version ?? this.version,
    fields: fields ?? this.fields,
  );
}

/// 纯 Dart 安全派生表达式求值器：支持基础四则运算、字符串拼接和常用数学函数。
final class _DerivedExpressionEvaluator {
  static Object? evaluate(
    String expression,
    Object? Function(String) resolve, {
    bool validateOnly = false,
  }) {
    final trimmed = expression.trim();
    if (trimmed.isEmpty || trimmed.length > 2048) {
      throw const _InvalidDerivedExpression('派生表达式长度无效');
    }
    final tokens = _tokenize(trimmed);
    if (tokens.length > 128) {
      throw const _InvalidDerivedExpression('表达式过长');
    }
    final parser = _Parser(tokens, resolve, validateOnly);
    final value = parser.parseExpression();
    if (!parser.isAtEnd) {
      throw const _InvalidDerivedExpression('表达式有多余内容');
    }
    return value;
  }

  static List<_Token> _tokenize(String input) {
    final tokens = <_Token>[];
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch.trim().isEmpty) {
        i++;
        continue;
      }
      if (ch == '\'' || ch == '"') {
        final quote = ch;
        i++;
        final buffer = StringBuffer();
        while (i < input.length && input[i] != quote) {
          if (input[i] == '\\' && i + 1 < input.length) {
            i++;
          }
          buffer.write(input[i]);
          i++;
        }
        if (i == input.length) {
          throw const _InvalidDerivedExpression('字符串缺少结束引号');
        }
        i++;
        tokens.add(_Token(_TokenType.string, buffer.toString()));
        continue;
      }
      if ('+-*/%(),'.contains(ch)) {
        tokens.add(_Token(_TokenType.symbol, ch));
        i++;
        continue;
      }
      if (_isDigit(ch) ||
          (ch == '.' && i + 1 < input.length && _isDigit(input[i + 1]))) {
        final start = i;
        while (i < input.length && (_isDigit(input[i]) || input[i] == '.')) {
          i++;
        }
        tokens.add(_Token(_TokenType.number, input.substring(start, i)));
        continue;
      }
      if (_isIdentStart(ch)) {
        final start = i;
        while (i < input.length && _isIdentPart(input[i])) {
          i++;
        }
        tokens.add(_Token(_TokenType.ident, input.substring(start, i)));
        continue;
      }
      throw _InvalidDerivedExpression('不支持的字符：$ch');
    }
    return tokens;
  }

  static bool _isDigit(String ch) =>
      ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;

  static bool _isIdentStart(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        code == 95;
  }

  static bool _isIdentPart(String ch) =>
      _isIdentStart(ch) || _isDigit(ch) || ch == '.';
}

final class _InvalidDerivedExpression extends FormatException {
  const _InvalidDerivedExpression(super.message);
}

enum _TokenType { number, string, ident, symbol }

final class _Token {
  const _Token(this.type, this.lexeme);
  final _TokenType type;
  final String lexeme;
}

final class _Parser {
  _Parser(this.tokens, this.resolve, this.validateOnly);
  final List<_Token> tokens;
  final Object? Function(String) resolve;
  final bool validateOnly;
  int _index = 0;

  bool get isAtEnd => _index >= tokens.length;
  _Token get _current => tokens[_index];

  bool _matchSymbol(String symbol) {
    if (!isAtEnd &&
        _current.type == _TokenType.symbol &&
        _current.lexeme == symbol) {
      _index++;
      return true;
    }
    return false;
  }

  Object? parseExpression() => _parseAdditive();

  Object? _parseAdditive() {
    var left = _parseMultiplicative();
    while (!isAtEnd &&
        _current.type == _TokenType.symbol &&
        (_current.lexeme == '+' || _current.lexeme == '-')) {
      final op = _current.lexeme;
      _index++;
      final right = _parseMultiplicative();
      if (op == '+') {
        if (left is String || right is String) {
          left = '${left ?? ''}${right ?? ''}';
        } else {
          left = _asNum(left) + _asNum(right);
        }
      } else {
        left = _asNum(left) - _asNum(right);
      }
    }
    return left;
  }

  Object? _parseMultiplicative() {
    var left = _parseUnary();
    while (!isAtEnd &&
        _current.type == _TokenType.symbol &&
        (_current.lexeme == '*' ||
            _current.lexeme == '/' ||
            _current.lexeme == '%')) {
      final op = _current.lexeme;
      _index++;
      final right = _parseUnary();
      final l = _asNum(left);
      final r = _asNum(right);
      if (op == '*') {
        left = l * r;
      } else {
        if (r == 0 && !validateOnly) {
          throw const _InvalidDerivedExpression('派生表达式除数为零');
        }
        left = r == 0 ? 0 : (op == '/' ? l / r : l % r);
      }
    }
    return left;
  }

  Object? _parseUnary() {
    if (_matchSymbol('-')) {
      return -_asNum(_parseUnary());
    }
    return _parsePrimary();
  }

  Object? _parsePrimary() {
    if (isAtEnd) throw const _InvalidDerivedExpression('派生表达式不完整');
    final token = _current;
    if (token.type == _TokenType.number) {
      _index++;
      return parseRuleNumber(token.lexeme) ??
          (throw const _InvalidDerivedExpression('派生表达式数字无效'));
    }
    if (token.type == _TokenType.string) {
      _index++;
      return token.lexeme;
    }
    if (token.type == _TokenType.ident) {
      _index++;
      if (_matchSymbol('(')) {
        final args = <Object?>[];
        if (!_matchSymbol(')')) {
          do {
            args.add(parseExpression());
          } while (_matchSymbol(','));
          if (!_matchSymbol(')')) {
            throw const _InvalidDerivedExpression('派生表达式缺少右括号');
          }
        }
        return _callFunction(token.lexeme, args);
      }
      if (token.lexeme == 'true') return true;
      if (token.lexeme == 'false') return false;
      if (token.lexeme.endsWith('.') || token.lexeme.contains('..')) {
        throw const _InvalidDerivedExpression('派生变量路径无效');
      }
      return resolve(token.lexeme);
    }
    if (_matchSymbol('(')) {
      final inner = parseExpression();
      if (!_matchSymbol(')')) {
        throw const _InvalidDerivedExpression('派生表达式缺少右括号');
      }
      return inner;
    }
    throw _InvalidDerivedExpression('无法解析：${token.lexeme}');
  }

  num _asNum(Object? value) {
    if (value is bool) return value ? 1 : 0;
    if (validateOnly) return 1;
    return parseRuleNumber(value) ??
        (throw const _InvalidDerivedExpression('派生操作数不是有效数字'));
  }

  Object? _callFunction(String name, List<Object?> args) {
    final count = switch (name) {
      'clamp' => 3,
      'min' || 'max' => 2,
      'round' || 'floor' || 'ceil' || 'abs' => 1,
      'concat' => args.length,
      _ => throw _InvalidDerivedExpression('不支持的派生函数：$name'),
    };
    if (count != args.length) {
      throw _InvalidDerivedExpression('派生函数参数数量错误：$name');
    }
    switch (name) {
      case 'clamp':
        final val = _asNum(args[0]);
        final minVal = _asNum(args[1]);
        final maxVal = _asNum(args[2]);
        if (minVal > maxVal) {
          throw const _InvalidDerivedExpression('派生钳位范围无效');
        }
        if (val < minVal) return minVal;
        if (val > maxVal) return maxVal;
        return val;
      case 'min':
        final a = _asNum(args[0]);
        final b = _asNum(args[1]);
        return a < b ? a : b;
      case 'max':
        final a = _asNum(args[0]);
        final b = _asNum(args[1]);
        return a > b ? a : b;
      case 'round':
        return _asNum(args[0]).round();
      case 'floor':
        return _asNum(args[0]).floor();
      case 'ceil':
        return _asNum(args[0]).ceil();
      case 'abs':
        return _asNum(args[0]).abs();
      case 'concat':
        return args.map((e) => e?.toString() ?? '').join();
      default:
        return null;
    }
  }
}
