// 编译插件声明的字面量命令与 JSON 补丁语法，按发布片段原子重放安全变量操作。
part of 'nyx_declarative_extensions.dart';

const _syntaxInputLimit = 512 * 1024;
const _syntaxPayloadLimit = 256 * 1024;
const _syntaxPatchLimit = 1024;
const _syntaxRuleInputLimit = RuleImportDetector.maxInputLength;
const _syntaxRuleDepthLimit = 64;
const _syntaxRuleNodeLimit = _syntaxRuleInputLimit;
const _unsafeSyntaxKeys = {'__proto__', 'prototype', 'constructor'};

Map<String, Object?> _syntaxVariables(Map<String, Object?> value) {
  try {
    return VariableValues(value).entries;
  } on Object {
    throw const FormatException('Invalid or oversized variable tree');
  }
}

Object? _syntaxJson(
  String source, {
  int maxUnits = _syntaxPayloadLimit,
  int maxDepth = VariableValues.maxDepth + 3,
  int maxNodes = VariableValues.maxNodes + _syntaxPatchLimit * 4 + 2,
  bool byteBound = true,
}) {
  if (source.length > maxUnits ||
      (byteBound && utf8.encode(source).length > maxUnits)) {
    throw const FormatException('Payload text limit exceeded');
  }
  // JSON Patch 的数组、操作对象与包装键不占用变量值本身的深度与节点额度。
  return decodeStrictJsonText(source, maxDepth: maxDepth, maxNodes: maxNodes);
}

Map<String, Object?> _mutableSyntaxObject(Map<String, Object?> value) => {
  for (final entry in value.entries)
    entry.key: _mutableSyntaxValue(entry.value),
};

Object? _mutableSyntaxValue(Object? value) => value is Map<String, Object?>
    ? _mutableSyntaxObject(value)
    : value is List
    ? <Object?>[for (final item in value) _mutableSyntaxValue(item)]
    : value;

final class _SyntaxPatch {
  const _SyntaxPatch(this.operation, this.path, this.value);
  final String operation;
  final String path;
  final Object? value;
}

/// Syntax is data, never a callback: operations map external names to one of
/// set/insert/add/assign/remove. Array insertion is distinct from numeric add.
final class _PatchSyntax {
  const _PatchSyntax({
    required this.commands,
    required this.jsonOperations,
    required this.wrapper,
    required this.pathStyle,
    required this.preserveScalarTuple,
    required this.skipMarkup,
    required this.stripUnclosed,
    required this.trimStripped,
    required this.preserveInvalidBase,
  });

  final _CommandSyntax? commands;
  final Map<String, String> jsonOperations;
  final String? wrapper;
  final String pathStyle;
  final bool preserveScalarTuple;
  final bool skipMarkup;
  final bool stripUnclosed;
  final bool trimStripped;
  final bool preserveInvalidBase;

  static _PatchSyntax read(Object? value) {
    final data = _object(value, {
      'commands',
      'jsonPatch',
      'pathStyle',
      'preserveScalarTuple',
      'skipMarkup',
      'stripUnclosed',
      'trimStripped',
      'preserveInvalidBase',
    });
    final commands = data.containsKey('commands')
        ? _CommandSyntax.read(data['commands'])
        : null;
    final json = data.containsKey('jsonPatch')
        ? _object(data['jsonPatch'], {'operations', 'wrapper'})
        : null;
    final operations = json == null
        ? const <String, String>{}
        : _syntaxOperations(json['operations']);
    if (commands == null && operations.isEmpty) {
      throw const FormatException('Expected command or JSON patch syntax');
    }
    final style = data['pathStyle'] ?? 'dotOrPointer';
    if (!{'dotOrPointer', 'dot', 'pointer'}.contains(style)) {
      throw const FormatException('Invalid path syntax');
    }
    return _PatchSyntax(
      commands: commands,
      jsonOperations: operations,
      wrapper: json == null ? null : _optionalString(json, 'wrapper', 128),
      pathStyle: style as String,
      preserveScalarTuple: _boolean(data, 'preserveScalarTuple'),
      skipMarkup: _boolean(data, 'skipMarkup'),
      stripUnclosed: _boolean(data, 'stripUnclosed'),
      trimStripped: _boolean(data, 'trimStripped'),
      preserveInvalidBase: _boolean(data, 'preserveInvalidBase'),
    );
  }

  String strip(_BlockPattern pattern, String source) {
    if (source.length > pattern.inputLimit ||
        utf8.encode(source).length > pattern.inputLimit) {
      return source;
    }
    final output = StringBuffer();
    var cursor = 0;
    var count = 0;
    while (true) {
      final start = pattern.find(source, pattern.prefix, cursor);
      if (start < 0) break;
      final body = start + pattern.prefix.length;
      final close = pattern.find(source, pattern.suffix, body);
      if (++count > NyxDeclarativeExtensions.maxBlocks ||
          (close >= 0 && close - body > pattern.payloadLimit)) {
        return source;
      }
      output.write(source.substring(cursor, start));
      if (close < 0) {
        if (!stripUnclosed) return source;
        cursor = source.length;
        break;
      }
      cursor = close + pattern.suffix.length;
    }
    output.write(source.substring(cursor));
    final result = output.toString();
    return trimStripped ? result.trim() : result;
  }

  List<_SyntaxPatch> parse(String source) {
    if (source.length > _syntaxPayloadLimit ||
        utf8.encode(source).length > _syntaxPayloadLimit) {
      throw const FormatException('Patch payload limit exceeded');
    }
    final text = source.trim();
    final jsonPayload = _extractJsonPatchPayload(text);
    if (jsonPayload != null) {
      if (jsonOperations.isEmpty) {
        throw const FormatException('JSON patch syntax not declared');
      }
      final decoded = _syntaxJson(jsonPayload);
      final Object? rows = decoded is List
          ? decoded
          : decoded is Map<String, Object?> && decoded['op'] is String
          ? [decoded]
          : decoded is Map<String, Object?> &&
                decoded.length == 1 &&
                wrapper != null
          ? decoded[wrapper]
          : null;
      if (rows is! List || rows.length > _syntaxPatchLimit) {
        throw const FormatException('Invalid patch array');
      }
      return [for (final row in rows) _jsonPatch(row)];
    }
    final grammar = commands;
    if (grammar == null) {
      throw const FormatException('Command syntax not declared');
    }
    return [
      for (final call in grammar.calls(text, skipMarkup: skipMarkup))
        _SyntaxPatch(call.operation, call.path, call.value),
    ];
  }

  static final _jsonPatchTag = RegExp(
    r'<(?:jsonpatch|json_patch)\b[^>]*>([\s\S]*?)</(?:jsonpatch|json_patch)\s*>',
    caseSensitive: false,
  );

  String? _extractJsonPatchPayload(String text) {
    if (text.startsWith('[') || text.startsWith('{')) return text;
    if (jsonOperations.isEmpty) return null;
    final match = _jsonPatchTag.firstMatch(text);
    final inner = match?.group(1)?.trim();
    if (inner != null && (inner.startsWith('[') || inner.startsWith('{'))) {
      return inner;
    }
    return null;
  }

  _SyntaxPatch _jsonPatch(Object? value) {
    if (value is! Map<String, Object?> ||
        value['op'] is! String ||
        value['path'] is! String) {
      throw const FormatException('Invalid patch operation');
    }
    final operation = jsonOperations[value['op']];
    if (operation == null ||
        (operation != 'remove' && !value.containsKey('value'))) {
      throw const FormatException('Unsupported patch operation');
    }
    return _SyntaxPatch(operation, value['path'] as String, value['value']);
  }

  Map<String, Object?> apply(
    Map<String, Object?> base,
    List<_SyntaxPatch> patches,
  ) {
    if (patches.length > _syntaxPatchLimit) {
      throw const FormatException('Patch count limit exceeded');
    }
    var current = _syntaxVariables(base);
    for (final patch in patches) {
      final next = _mutableSyntaxObject(current);
      _apply(next, _path(patch.path), 0, patch);
      current = _syntaxVariables(next);
    }
    return current;
  }

  List<String> _path(String value) {
    final pointer = value.startsWith('/');
    if ((pathStyle == 'pointer' && !pointer) ||
        (pathStyle == 'dot' && pointer)) {
      throw const FormatException('Path does not match declared syntax');
    }
    final parts = pointer
        ? value.substring(1).split('/').map(_decodeSyntaxPointer).toList()
        : value.split('.');
    if (parts.isEmpty || parts.length > VariableValues.maxDepth) {
      throw const FormatException('Path nesting limit exceeded');
    }
    for (final part in parts) {
      try {
        VariableValues.checkKey(part);
      } on Object {
        throw const FormatException('Invalid patch path');
      }
    }
    return parts;
  }

  void _apply(Object? node, List<String> path, int at, _SyntaxPatch patch) {
    final key = path[at];
    final leaf = at == path.length - 1;
    if (node is Map<String, Object?>) {
      if (leaf) {
        if (patch.operation == 'remove') {
          if (!node.containsKey(key)) {
            throw const FormatException('Missing removal target');
          }
          node.remove(key);
        } else {
          node[key] = _value(node[key], patch);
        }
      } else {
        final child = node.containsKey(key) ? node[key] : <String, Object?>{};
        _apply(child, path, at + 1, patch);
        node[key] = child;
      }
      return;
    }
    if (node is List<Object?>) {
      if (leaf && patch.operation == 'insert' && key == '-') {
        node.add(_mutableSyntaxValue(patch.value));
        return;
      }
      if (!RegExp(r'^(?:0|[1-9][0-9]{0,3})$').hasMatch(key)) {
        throw const FormatException('Invalid array index');
      }
      final index = int.parse(key);
      if (index >= VariableValues.maxCollectionLength ||
          index > node.length ||
          (!leaf && index == node.length)) {
        throw const FormatException('Array index out of range');
      }
      if (!leaf) {
        _apply(node[index], path, at + 1, patch);
      } else if (patch.operation == 'remove') {
        if (index == node.length) {
          throw const FormatException('Missing removal target');
        }
        node.removeAt(index);
      } else if (patch.operation == 'insert') {
        node.insert(index, _mutableSyntaxValue(patch.value));
      } else if (index == node.length) {
        if (patch.operation == 'add') {
          throw const FormatException('Missing increment target');
        }
        node.add(_value(null, patch));
      } else {
        node[index] = _value(node[index], patch);
      }
      return;
    }
    throw const FormatException('Patch parent is not a container');
  }

  Object? _value(Object? old, _SyntaxPatch patch) {
    final tuple =
        preserveScalarTuple &&
            old is List &&
            old.length == 2 &&
            old[1] is String &&
            old[0] is! Map &&
            old[0] is! List
        ? old
        : null;
    final value = _mutableSyntaxValue(patch.value);
    switch (patch.operation) {
      case 'insert':
        return value;
      case 'set':
        return tuple != null && value is! Map && value is! List
            ? <Object?>[value, tuple[1]]
            : value;
      case 'add':
        final previous = tuple == null ? old : tuple[0];
        if (previous is! num || value is! num || !(previous + value).isFinite) {
          throw const FormatException('Expected finite numeric increment');
        }
        return tuple == null
            ? previous + value
            : <Object?>[previous + value, tuple[1]];
      case 'assign':
        if (value is! Map<String, Object?> ||
            (old != null && old is! Map<String, Object?>)) {
          throw const FormatException('Expected object assignment');
        }
        return <String, Object?>{...?(old as Map<String, Object?>?), ...value};
      default:
        throw const FormatException('Invalid patch operation');
    }
  }
}

String _decodeSyntaxPointer(String source) {
  final output = StringBuffer();
  for (var index = 0; index < source.length; index++) {
    if (source[index] != '~') {
      output.write(source[index]);
    } else {
      if (++index >= source.length) {
        throw const FormatException('Invalid JSON pointer escape');
      }
      output.write(switch (source[index]) {
        '0' => '~',
        '1' => '/',
        _ => throw const FormatException('Invalid JSON pointer escape'),
      });
    }
  }
  return output.toString();
}

Map<String, String> _syntaxOperations(Object? value) {
  if (value is! Map || value.isEmpty || value.length > 16) {
    throw const FormatException('Expected bounded operation mapping');
  }
  return Map.unmodifiable({
    for (final entry in value.entries)
      _string(entry.key, 64): switch (entry.value) {
        'set' ||
        'insert' ||
        'add' ||
        'assign' ||
        'remove' => entry.value as String,
        _ => throw const FormatException('Unknown variable operation'),
      },
  });
}

final class _SyntaxCall {
  const _SyntaxCall(
    this.operation,
    this.path,
    this.value,
    this.oldValue,
    this.checksOldValue,
    this.next,
  );
  final String operation;
  final String path;
  final Object? value;
  final Object? oldValue;
  final bool checksOldValue;
  final int next;
}

final class _CommandSyntax {
  const _CommandSyntax(
    this.prefix,
    this.operations,
    this.rootArguments,
    this.allowOldValue,
    this.allowUndefined,
    this.allowPrefixWhitespace,
  );
  final String prefix;
  final Map<String, String> operations;
  final Set<String> rootArguments;
  final bool allowOldValue;
  final bool allowUndefined;
  final bool allowPrefixWhitespace;

  RegExp get _prefixPattern =>
      RegExp(prefix.split('').map(RegExp.escape).join(r'\s*'));

  int? _prefixEnd(String source, int at) => allowPrefixWhitespace
      ? _prefixPattern.matchAsPrefix(source, at)?.end
      : source.startsWith(prefix, at)
      ? at + prefix.length
      : null;

  static _CommandSyntax read(Object? value) {
    final data = _object(value, {
      'prefix',
      'operations',
      'rootArguments',
      'allowOldValue',
      'allowUndefined',
      'allowPrefixWhitespace',
    });
    final roots = _syntaxStringList(data['rootArguments'], 16, 64).toSet();
    return _CommandSyntax(
      _string(data['prefix'], 64),
      _syntaxOperations(data['operations']),
      Set.unmodifiable(roots),
      _boolean(data, 'allowOldValue'),
      _boolean(data, 'allowUndefined'),
      _boolean(data, 'allowPrefixWhitespace'),
    );
  }

  List<_SyntaxCall> calls(String text, {bool skipMarkup = false}) {
    final result = <_SyntaxCall>[];
    var cursor = 0;
    while (true) {
      cursor = _syntaxTrivia(text, cursor);
      if (cursor >= text.length) break;
      if (skipMarkup && text[cursor] == '<') {
        final end = text.indexOf('>', cursor + 1);
        if (end < 0) throw const FormatException('Unclosed markup');
        cursor = end + 1;
        continue;
      }
      final call = readCall(text, cursor);
      result.add(call);
      if (result.length > _syntaxPatchLimit) {
        throw const FormatException('Command count limit exceeded');
      }
      cursor = call.next;
    }
    return result;
  }

  _SyntaxCall readCall(String source, int start) {
    final prefixEnd = _prefixEnd(source, start);
    if (prefixEnd == null) {
      throw const FormatException('Unrecognized command syntax');
    }
    var cursor = allowPrefixWhitespace
        ? _syntaxWhitespace(source, prefixEnd)
        : prefixEnd;
    final nameAt = cursor;
    while (cursor < source.length &&
        _syntaxIdentifierUnit(source.codeUnitAt(cursor))) {
      cursor++;
    }
    final operation = operations[source.substring(nameAt, cursor)];
    if (operation == null) throw const FormatException('Unknown command');
    cursor = _syntaxWhitespace(source, cursor);
    if (cursor >= source.length || source[cursor++] != '(') {
      throw const FormatException('Expected command arguments');
    }
    final parser = _LiteralSyntaxReader(
      source,
      cursor,
      allowUndefined: allowUndefined,
      identifiers: rootArguments,
    );
    final args = <Object?>[];
    while (true) {
      parser.cursor = _syntaxWhitespace(source, parser.cursor);
      if (parser.cursor >= source.length) {
        throw const FormatException('Invalid command arguments');
      }
      if (source[parser.cursor] == ')') {
        parser.cursor++;
        break;
      }
      if (args.length >= 3) {
        throw const FormatException('Command argument limit exceeded');
      }
      args.add(parser.read());
      parser.cursor = _syntaxWhitespace(source, parser.cursor);
      if (parser.cursor >= source.length) {
        throw const FormatException('Unclosed command');
      }
      if (source[parser.cursor] == ')') {
        parser.cursor++;
        break;
      }
      if (source[parser.cursor++] != ',') {
        throw const FormatException('Expected argument separator');
      }
    }
    final offset = args.isNotEmpty && args.first is _SyntaxIdentifier ? 1 : 0;
    final expected = operation == 'remove' ? 1 : 2;
    final oldCheck =
        allowOldValue && operation == 'set' && offset == 0 && args.length == 3;
    if ((!oldCheck && args.length != offset + expected) ||
        args[offset] is! String ||
        args.skip(offset).any((value) => value is _SyntaxIdentifier)) {
      throw const FormatException('Expected literal path and value');
    }
    return _SyntaxCall(
      operation,
      args[offset] as String,
      operation == 'remove' ? null : args.last,
      oldCheck ? args[1] : null,
      oldCheck,
      parser.cursor,
    );
  }
}

List<String> _syntaxStringList(Object? value, int maxItems, int maxUnits) {
  if (value == null) return const [];
  if (value is! List || value.length > maxItems) {
    throw const FormatException('Expected bounded string array');
  }
  final values = [for (final item in value) _string(item, maxUnits)];
  if (values.toSet().length != values.length) {
    throw const FormatException('Duplicate string');
  }
  return List.unmodifiable(values);
}

final class _SyntaxIdentifier {
  const _SyntaxIdentifier(this.value);
  final String value;
}

/// Restricted literal parser: strings, finite numbers, booleans, null, arrays
/// and object literals. It never resolves identifiers, accesses properties or
/// evaluates expressions; permitted root argument names are opaque sentinels.
final class _LiteralSyntaxReader {
  _LiteralSyntaxReader(
    this.source,
    this.cursor, {
    this.allowUndefined = false,
    this.identifiers = const {},
    this.maxDepth = VariableValues.maxDepth,
    this.maxNodes = VariableValues.maxNodes,
    this.maxCollectionLength = VariableValues.maxCollectionLength,
    this.maxStringLength = VariableValues.maxStringLength,
  });
  final String source;
  int cursor;
  int _nodes = 0;
  final bool allowUndefined;
  final Set<String> identifiers;
  final int maxDepth;
  final int maxNodes;
  final int maxCollectionLength;
  final int maxStringLength;

  Object? read([int depth = 0]) {
    if (++_nodes > maxNodes || depth > maxDepth) {
      throw const FormatException('Literal structure limit exceeded');
    }
    cursor = _syntaxWhitespace(source, cursor);
    if (cursor >= source.length) throw const FormatException('Missing literal');
    final character = source[cursor];
    if (character == '"' || character == "'") return string();
    if (character == '[') {
      cursor++;
      final values = <Object?>[];
      while (true) {
        cursor = _syntaxWhitespace(source, cursor);
        if (cursor >= source.length) {
          throw const FormatException('Unclosed array');
        }
        if (source[cursor] == ']') {
          cursor++;
          return values;
        }
        if (values.length >= maxCollectionLength) {
          throw const FormatException('Array length limit exceeded');
        }
        values.add(read(depth + 1));
        cursor = _syntaxWhitespace(source, cursor);
        if (cursor >= source.length) {
          throw const FormatException('Unclosed array');
        }
        if (source[cursor] == ']') {
          cursor++;
          return values;
        }
        if (source[cursor++] != ',') {
          throw const FormatException('Expected comma');
        }
      }
    }
    if (character == '{') {
      cursor++;
      final values = <String, Object?>{};
      while (true) {
        cursor = _syntaxWhitespace(source, cursor);
        if (cursor >= source.length) {
          throw const FormatException('Unclosed object');
        }
        if (source[cursor] == '}') {
          cursor++;
          return values;
        }
        if (values.length >= maxCollectionLength) {
          throw const FormatException('Object length limit exceeded');
        }
        final String key;
        if (source[cursor] == '"' || source[cursor] == "'") {
          key = string();
        } else {
          final start = cursor;
          while (cursor < source.length &&
              _syntaxIdentifierUnit(source.codeUnitAt(cursor))) {
            cursor++;
          }
          key = source.substring(start, cursor);
        }
        if (key.isEmpty ||
            _unsafeSyntaxKeys.contains(key) ||
            key.length > VariableValues.maxKeyLength ||
            values.containsKey(key)) {
          throw const FormatException('Invalid literal key');
        }
        cursor = _syntaxWhitespace(source, cursor);
        if (cursor >= source.length || source[cursor++] != ':') {
          throw const FormatException('Expected object colon');
        }
        values[key] = read(depth + 1);
        cursor = _syntaxWhitespace(source, cursor);
        if (cursor >= source.length) {
          throw const FormatException('Unclosed object');
        }
        if (source[cursor] == '}') {
          cursor++;
          return values;
        }
        if (source[cursor++] != ',') {
          throw const FormatException('Expected comma');
        }
      }
    }
    final start = cursor;
    while (cursor < source.length &&
        (_syntaxIdentifierUnit(source.codeUnitAt(cursor)) ||
            '+-.'.contains(source[cursor]))) {
      cursor++;
    }
    final token = source.substring(start, cursor);
    if (token == 'null' || token == 'undefined' && allowUndefined) return null;
    if (token == 'true') return true;
    if (token == 'false') return false;
    if (depth == 0 && identifiers.contains(token)) {
      return _SyntaxIdentifier(token);
    }
    final value = num.tryParse(token);
    if (value == null || !value.isFinite) {
      throw const FormatException('Expected finite literal');
    }
    return value;
  }

  String string() {
    final quote = source[cursor++];
    final output = StringBuffer();
    while (cursor < source.length) {
      final unit = source.codeUnitAt(cursor++);
      if (unit == quote.codeUnitAt(0)) return output.toString();
      if (unit < 32) throw const FormatException('Control in literal string');
      if (unit != 92) {
        output.writeCharCode(unit);
      } else {
        if (cursor >= source.length) {
          throw const FormatException('Unclosed escape');
        }
        final escape = source[cursor++];
        switch (escape) {
          case "'":
          case '"':
          case '\\':
          case '/':
            output.write(escape);
          case 'b':
            output.write('\b');
          case 'f':
            output.write('\f');
          case 'n':
            output.write('\n');
          case 'r':
            output.write('\r');
          case 't':
            output.write('\t');
          case 'u':
            if (cursor + 4 > source.length) {
              throw const FormatException('Short Unicode escape');
            }
            final value = int.tryParse(
              source.substring(cursor, cursor + 4),
              radix: 16,
            );
            if (value == null) {
              throw const FormatException('Invalid Unicode escape');
            }
            output.writeCharCode(value);
            cursor += 4;
          default:
            throw const FormatException('Unsupported string escape');
        }
      }
      if (output.length > maxStringLength) {
        throw const FormatException('Literal string limit exceeded');
      }
    }
    throw const FormatException('Unclosed literal string');
  }
}

bool _syntaxIdentifierUnit(int unit) =>
    unit == 36 ||
    unit == 95 ||
    unit >= 48 && unit <= 57 ||
    unit >= 65 && unit <= 90 ||
    unit >= 97 && unit <= 122;

int _syntaxWhitespace(String source, int at) {
  while (at < source.length && ' \t\r\n'.contains(source[at])) {
    at++;
  }
  return at;
}

int _syntaxTrivia(String source, int at) {
  while (true) {
    at = _syntaxWhitespace(source, at);
    if (at >= source.length) return at;
    if (source[at] == ';' || source[at] == ',') {
      at++;
      continue;
    }
    if (source.startsWith('//', at)) {
      final close = source.indexOf('\n', at + 2);
      at = close < 0 ? source.length : close + 1;
    } else if (source.startsWith('/*', at)) {
      final close = source.indexOf('*/', at + 2);
      if (close < 0) throw const FormatException('Unclosed comment');
      at = close + 2;
    } else {
      return at;
    }
  }
}
