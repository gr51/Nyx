// 编译并校验函数工具的有界 JSON Schema 子集，不静默忽略未实现的验证关键字。
import 'dart:convert';

final class NyxToolSchema {
  NyxToolSchema(Map<String, Object?> value)
    : value = _freeze(value, 0) as Map<String, Object?> {
    if (jsonEncode(this.value).length > 32768) {
      throw ArgumentError('工具参数 Schema 超过范围');
    }
    _compile(this.value, 0);
    if (this.value['type'] != 'object') {
      throw ArgumentError('工具参数根 Schema 必须是 object');
    }
  }

  final Map<String, Object?> value;
  final _compiledSchemas = Set<Object>.identity();
  static const _annotations = {
    r'$schema',
    r'$id',
    r'$comment',
    'title',
    'description',
    'default',
    'examples',
    'deprecated',
    'readOnly',
    'writeOnly',
  };
  static const _keywords = {
    'type',
    'properties',
    'required',
    'additionalProperties',
    'items',
    'prefixItems',
    'enum',
    'const',
    'anyOf',
    'oneOf',
    'allOf',
    'not',
    'minimum',
    'maximum',
    'exclusiveMinimum',
    'exclusiveMaximum',
    'multipleOf',
    'minLength',
    'maxLength',
    'minItems',
    'maxItems',
    'uniqueItems',
    'minProperties',
    'maxProperties',
    r'$defs',
    'definitions',
    r'$ref',
  };
  static const _types = {
    'object',
    'array',
    'string',
    'integer',
    'number',
    'boolean',
    'null',
  };

  static Object? _freeze(Object? value, int depth) {
    if (depth > 32) throw ArgumentError('工具 Schema 嵌套过深');
    if (value is Map<String, Object?>) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          entry.key: _freeze(entry.value, depth + 1),
      });
    }
    if (value is List) {
      return List<Object?>.unmodifiable([
        for (final item in value) _freeze(item, depth + 1),
      ]);
    }
    if (value == null ||
        value is String ||
        value is bool ||
        value is num && value.isFinite) {
      return value;
    }
    throw ArgumentError('工具 Schema 必须是 JSON');
  }

  void _compile(Object? node, int depth) {
    if (depth > 32) throw ArgumentError('工具 Schema 嵌套过深');
    if (node is bool) return;
    if (node is! Map<String, Object?>) throw ArgumentError('工具 Schema 无效');
    if (!_compiledSchemas.add(node)) return;
    for (final key in node.keys) {
      if (!_keywords.contains(key) && !_annotations.contains(key)) {
        throw ArgumentError('工具 Schema 不支持关键字 $key');
      }
    }
    final type = node['type'];
    if (type != null &&
        !(type is String && _types.contains(type)) &&
        !(type is List && type.isNotEmpty && type.every(_types.contains))) {
      throw ArgumentError('工具 Schema type 无效');
    }
    for (final key in ['properties', r'$defs', 'definitions']) {
      final children = node[key];
      if (children == null && !node.containsKey(key)) continue;
      if (children is! Map<String, Object?>) {
        throw ArgumentError('工具 Schema $key 无效');
      }
      for (final child in children.values) {
        _compile(child, depth + 1);
      }
    }
    final required = node['required'];
    if (node.containsKey('required') &&
        (required is! List ||
            required.any((v) => v is! String) ||
            required.toSet().length != required.length)) {
      throw ArgumentError('工具 Schema required 无效');
    }
    for (final key in ['items', 'additionalProperties', 'not']) {
      if (node.containsKey(key)) _compile(node[key], depth + 1);
    }
    for (final key in ['anyOf', 'oneOf', 'allOf', 'prefixItems']) {
      if (!node.containsKey(key)) continue;
      final children = node[key];
      if (children is! List || children.isEmpty) {
        throw ArgumentError('工具 Schema $key 无效');
      }
      for (final child in children) {
        _compile(child, depth + 1);
      }
    }
    if (node.containsKey('enum') &&
        (node['enum'] is! List || (node['enum'] as List).isEmpty)) {
      throw ArgumentError('工具 Schema enum 无效');
    }
    for (final key in [
      'minimum',
      'maximum',
      'exclusiveMinimum',
      'exclusiveMaximum',
      'multipleOf',
    ]) {
      if (!node.containsKey(key)) continue;
      final n = node[key];
      if (n is! num || !n.isFinite || key == 'multipleOf' && n <= 0) {
        throw ArgumentError('工具 Schema $key 无效');
      }
    }
    for (final key in [
      'minLength',
      'maxLength',
      'minItems',
      'maxItems',
      'minProperties',
      'maxProperties',
    ]) {
      if (node.containsKey(key) &&
          (node[key] is! int || (node[key] as int) < 0)) {
        throw ArgumentError('工具 Schema $key 无效');
      }
    }
    if (node.containsKey('uniqueItems') && node['uniqueItems'] is! bool) {
      throw ArgumentError('工具 Schema uniqueItems 无效');
    }
    if (node.containsKey(r'$ref')) {
      _compile(_resolve(node[r'$ref']), depth + 1);
    }
  }

  Object? _resolve(Object? ref) {
    if (ref is! String || !ref.startsWith('#/')) {
      throw ArgumentError('工具 Schema 仅支持本地 JSON Pointer 引用');
    }
    Object? node = value;
    for (final part in ref.substring(2).split('/')) {
      final key = part.replaceAll('~1', '/').replaceAll('~0', '~');
      if (node is! Map<String, Object?> || !node.containsKey(key)) {
        throw ArgumentError('工具 Schema 引用不存在');
      }
      node = node[key];
    }
    if (node is! bool && node is! Map<String, Object?>) {
      throw ArgumentError('工具 Schema 引用无效');
    }
    return node;
  }

  void validate(Object? arguments) {
    var work = 0;
    bool matches(Object? schema, Object? item, int depth) {
      if (++work > 32768 || depth > 48) throw ArgumentError('工具参数验证超过范围');
      if (schema is bool) return schema;
      final s = schema as Map<String, Object?>;
      if (s.containsKey(r'$ref') &&
          !matches(_resolve(s[r'$ref']), item, depth + 1)) {
        return false;
      }
      bool hasType(Object? type) => switch (type) {
        'object' => item is Map<String, Object?>,
        'array' => item is List,
        'string' => item is String,
        'integer' =>
          item is num && item.isFinite && item == item.truncateToDouble(),
        'number' => item is num && item.isFinite,
        'boolean' => item is bool,
        'null' => item == null,
        _ => false,
      };
      final type = s['type'];
      if (type != null && !(type is List ? type.any(hasType) : hasType(type))) {
        return false;
      }
      if (s.containsKey('const') && !_equal(s['const'], item)) return false;
      if (s['enum'] case final List values) {
        if (!values.any((v) => _equal(v, item))) return false;
      }
      for (final key in ['allOf', 'anyOf', 'oneOf']) {
        if (s[key] case final List branches) {
          var count = 0;
          for (final branch in branches) {
            if (matches(branch, item, depth + 1)) count++;
          }
          if (key == 'allOf' && count != branches.length ||
              key == 'anyOf' && count == 0 ||
              key == 'oneOf' && count != 1) {
            return false;
          }
        }
      }
      if (s.containsKey('not') && matches(s['not'], item, depth + 1)) {
        return false;
      }
      bool sizeOk(int n, String min, String max) =>
          (s[min] == null || n >= (s[min] as int)) &&
          (s[max] == null || n <= (s[max] as int));
      if (item is Map<String, Object?>) {
        if (!sizeOk(item.length, 'minProperties', 'maxProperties')) {
          return false;
        }
        final required = s['required'] as List? ?? const [];
        if (required.any((key) => !item.containsKey(key))) return false;
        final properties = s['properties'] as Map<String, Object?>? ?? const {};
        for (final entry in item.entries) {
          if (properties.containsKey(entry.key)) {
            if (!matches(properties[entry.key], entry.value, depth + 1)) {
              return false;
            }
          } else if (s.containsKey('additionalProperties') &&
              !matches(s['additionalProperties'], entry.value, depth + 1)) {
            return false;
          }
        }
      }
      if (item is List) {
        if (!sizeOk(item.length, 'minItems', 'maxItems')) return false;
        final prefix = s['prefixItems'] as List? ?? const [];
        for (var i = 0; i < item.length; i++) {
          if (i < prefix.length) {
            if (!matches(prefix[i], item[i], depth + 1)) return false;
          } else if (s.containsKey('items') &&
              !matches(s['items'], item[i], depth + 1)) {
            return false;
          }
        }
        if (s['uniqueItems'] == true) {
          for (var i = 0; i < item.length; i++) {
            for (var j = 0; j < i; j++) {
              if (++work > 32768) throw ArgumentError('工具参数验证超过范围');
              if (_equal(item[i], item[j])) return false;
            }
          }
        }
      }
      if (item is String &&
          !sizeOk(item.runes.length, 'minLength', 'maxLength')) {
        return false;
      }
      if (item is num) {
        if (s['minimum'] case final num n) {
          if (item < n) return false;
        }
        if (s['maximum'] case final num n) {
          if (item > n) return false;
        }
        if (s['exclusiveMinimum'] case final num n) {
          if (item <= n) return false;
        }
        if (s['exclusiveMaximum'] case final num n) {
          if (item >= n) return false;
        }
        if (s['multipleOf'] case final num n) {
          final ratio = item / n;
          if (!ratio.isFinite || (ratio - ratio.round()).abs() > 1e-9) {
            return false;
          }
        }
      }
      return true;
    }

    if (arguments is! Map<String, Object?> || !matches(value, arguments, 0)) {
      throw ArgumentError('工具参数不符合声明的 Schema');
    }
  }

  static bool _equal(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _equal(a[key], b[key]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every((i) => _equal(a[i], b[i]));
    }
    return a == b;
  }
}
