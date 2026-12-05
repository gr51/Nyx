// 校验并冻结高级生成的 JSON Schema、函数工具和工具选择，供 SDK 与 HTTP 请求共用。
import 'dart:convert';

final class NyxGenerationOptions {
  NyxGenerationOptions({
    Map<String, Object?>? jsonSchema,
    Iterable<Map<String, Object?>> tools = const [],
    Object? toolChoice,
  }) : jsonSchema = jsonSchema == null ? null : _object(jsonSchema),
       tools = List.unmodifiable(tools.map(_object)),
       toolChoice = _freeze(toolChoice) {
    if (utf8.encode(jsonEncode(toRequestBody())).length > 65536 ||
        this.tools.length > 64) {
      throw ArgumentError('高级生成参数超出范围');
    }
    final schema = this.jsonSchema;
    if (schema != null) {
      if (schema['name'] is! String ||
          !_name.hasMatch(schema['name'] as String) ||
          schema['description'] != null && schema['description'] is! String ||
          schema['strict'] != null && schema['strict'] is! bool) {
        throw ArgumentError('json_schema 名称或 strict 无效');
      }
      _schema(schema['schema'] ?? schema['value'], 0);
    }
    final names = <String>{};
    for (final tool in this.tools) {
      final function = tool['function'];
      if (tool['type'] != 'function' || function is! Map<String, Object?>) {
        throw ArgumentError('仅支持 function 工具');
      }
      final name = function['name'];
      if (name is! String ||
          !_name.hasMatch(name) ||
          !names.add(name) ||
          function['description'] != null &&
              function['description'] is! String ||
          function['strict'] != null && function['strict'] is! bool) {
        throw ArgumentError('工具定义无效');
      }
      if (function['parameters'] != null) _schema(function['parameters'], 0);
    }
    final choice = this.toolChoice;
    if (choice != null) {
      if (this.tools.isEmpty) throw ArgumentError('tool_choice 需要 tools');
      if (choice is String) {
        if (!const {'auto', 'none', 'required'}.contains(choice)) {
          throw ArgumentError('tool_choice 无效');
        }
      } else if (choice is Map<String, Object?>) {
        final function = choice['function'];
        if (choice['type'] != 'function' ||
            function is! Map ||
            !names.contains(function['name'])) {
          throw ArgumentError('tool_choice 必须引用已声明工具');
        }
      } else {
        throw ArgumentError('tool_choice 无效');
      }
    }
  }

  static final _name = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  final Map<String, Object?>? jsonSchema;
  final List<Map<String, Object?>> tools;
  final Object? toolChoice;
  bool get isEmpty => jsonSchema == null && tools.isEmpty;

  Map<String, Object?> toRequestBody() => {
    if (jsonSchema case final schema?)
      'response_format': {
        'type': 'json_schema',
        'json_schema': {
          'name': schema['name'],
          if (schema['description'] != null)
            'description': schema['description'],
          'schema': schema['schema'] ?? schema['value'],
          if (schema['strict'] != null) 'strict': schema['strict'],
        },
      },
    if (tools.isNotEmpty) 'tools': tools,
    if (toolChoice != null) 'tool_choice': toolChoice,
  };

  static Map<String, Object?> _object(Map<String, Object?> value) =>
      _freeze(value) as Map<String, Object?>;

  static Object? _freeze(Object? value, [int depth = 0]) {
    if (depth > 40) throw ArgumentError('高级生成参数嵌套过深');
    if (value is Map<String, Object?>) {
      return Map<String, Object?>.unmodifiable({
        for (final e in value.entries) e.key: _freeze(e.value, depth + 1),
      });
    }
    if (value is List) {
      return List<Object?>.unmodifiable(
        value.map((v) => _freeze(v, depth + 1)),
      );
    }
    if (value == null ||
        value is String ||
        value is bool ||
        value is num && value.isFinite) {
      return value;
    }
    throw ArgumentError('高级生成参数必须是 JSON');
  }

  static void _schema(Object? value, int depth) {
    if (depth > 32) throw ArgumentError('JSON Schema 嵌套过深');
    if (depth > 0 && value is bool) return;
    if (value is! Map<String, Object?>) {
      throw ArgumentError('JSON Schema 必须是对象');
    }
    const types = {
      'object',
      'array',
      'string',
      'number',
      'integer',
      'boolean',
      'null',
    };
    final type = value['type'];
    if (type != null &&
        !(type is String && types.contains(type)) &&
        !(type is List && type.isNotEmpty && type.every(types.contains))) {
      throw ArgumentError('JSON Schema type 无效');
    }
    for (final key in const [
      'properties',
      r'$defs',
      'definitions',
      'patternProperties',
    ]) {
      if (!value.containsKey(key)) continue;
      final children = value[key];
      if (children is! Map<String, Object?>) {
        throw ArgumentError('JSON Schema $key 无效');
      }
      for (final child in children.values) {
        _schema(child, depth + 1);
      }
    }
    final required = value['required'];
    if (required != null &&
        (required is! List ||
            required.any((v) => v is! String) ||
            required.toSet().length != required.length)) {
      throw ArgumentError('JSON Schema required 无效');
    }
    for (final key in const [
      'items',
      'additionalProperties',
      'not',
      'if',
      'then',
      'else',
      'contains',
    ]) {
      if (value.containsKey(key)) _schema(value[key], depth + 1);
    }
    for (final key in const ['allOf', 'anyOf', 'oneOf', 'prefixItems']) {
      if (!value.containsKey(key)) continue;
      final children = value[key];
      if (children is! List || children.isEmpty) {
        throw ArgumentError('JSON Schema $key 无效');
      }
      for (final child in children) {
        _schema(child, depth + 1);
      }
    }
    if (value.containsKey('enum') &&
            (value['enum'] is! List || (value['enum'] as List).isEmpty) ||
        value.containsKey(r'$ref') && value[r'$ref'] is! String) {
      throw ArgumentError('JSON Schema enum 或引用无效');
    }
    for (final key in const [
      'minLength',
      'maxLength',
      'minItems',
      'maxItems',
      'minProperties',
      'maxProperties',
    ]) {
      if (value[key] != null &&
          (value[key] is! int || (value[key] as int) < 0)) {
        throw ArgumentError('JSON Schema $key 无效');
      }
    }
  }
}
