// 在解码前拒绝重复对象键与过深嵌套，供严格版本文档复用。
import 'dart:convert';

Object? decodeStrictJson(
  List<int> bytes, {
  int? maxBytes,
  int maxDepth = 16,
  bool rejectDuplicateKeys = true,
}) {
  if (bytes.isEmpty || (maxBytes != null && bytes.length > maxBytes)) {
    throw const FormatException('Invalid document size');
  }
  return decodeStrictJsonText(
    utf8.decode(bytes),
    maxDepth: maxDepth,
    rejectDuplicateKeys: rejectDuplicateKeys,
  );
}

/// 预检后解码；指定根字段时，严格深度与重复键检查只应用于匹配格式，
/// 但所有格式均受安全最大嵌套深度保护，防止深嵌套 JSON 触发 StackOverflowError。
const maxSafeJsonNestingDepth = 128;

Object? decodeStrictJsonText(
  String source, {
  required int maxDepth,
  int? maxNodes,
  bool rejectDuplicateKeys = true,
  ({String key, String value})? onlyWhenRootField,
}) {
  final stack = <({bool object, Set<String>? keys})>[];
  var nodes = 0;
  var strict = onlyWhenRootField == null;
  String? violation;
  void recordViolation(String message) {
    if (strict) throw FormatException(message);
    violation ??= message;
  }
  int skipWhitespace(int index) {
    while (index < source.length && ' \t\r\n'.contains(source[index])) {
      index++;
    }
    return index;
  }

  bool isObjectKey(int start) {
    var index = start + 1;
    var escaped = false;
    while (index < source.length) {
      final current = source[index++];
      if (escaped) {
        escaped = false;
      } else if (current.codeUnitAt(0) == 0x5c) {
        escaped = true;
      } else if (current == '"') {
        return skipWhitespace(index) < source.length &&
            source[skipWhitespace(index)] == ':';
      }
    }
    return false;
  }

  var rootFieldValueStart = -1;
  var i = 0;
  while (i < source.length) {
    final char = source[i++];
    final isRootFieldValue = i - 1 == rootFieldValueStart;
    if (maxNodes != null &&
        (char == '{' || char == '[' ||
            (!' \t\r\n,:{}[]"'.contains(char) &&
                (i == 1 || ' \t\r\n,:{}[]'.contains(source[i - 2]))))) {
      if (++nodes > maxNodes) throw const FormatException('Document node limit');
    }
    if (char == '{' || char == '[') {
      stack.add((
        object: char == '{',
        keys: char == '{' &&
                stack.length < maxDepth &&
                (rejectDuplicateKeys ||
                    (stack.isEmpty && onlyWhenRootField != null))
            ? <String>{}
            : null,
      ));
      if (stack.length > maxSafeJsonNestingDepth) {
        throw const FormatException('Document nesting limit');
      }
      if (stack.length > maxDepth) {
        recordViolation('Document nesting limit');
      }
    } else if (char == '}' || char == ']') {
      if (stack.isEmpty || stack.last.object != (char == '}')) {
        throw const FormatException('Invalid JSON structure');
      }
      stack.removeLast();
    } else if (char == '"') {
      final start = i - 1;
      var escaped = false;
      var closed = false;
      while (i < source.length) {
        final current = source[i++];
        if (escaped) {
          escaped = false;
        } else if (current == r'\') {
          escaped = true;
        } else if (current == '"') {
          closed = true;
          break;
        }
      }
      if (!closed) {
        throw const FormatException('Unclosed JSON string');
      }
      if (maxNodes != null && !isObjectKey(start) && ++nodes > maxNodes) {
        throw const FormatException('Document node limit');
      }
      if (isRootFieldValue && onlyWhenRootField != null &&
          jsonDecode(source.substring(start, i)) == onlyWhenRootField.value) {
        strict = true;
        if (violation != null) throw FormatException(violation!);
      }
      final next = skipWhitespace(i);
      if (next < source.length && source[next] == ':' &&
          stack.isNotEmpty && stack.last.keys != null) {
        final key = jsonDecode(source.substring(start, i)) as String;
        if (rejectDuplicateKeys && !stack.last.keys!.add(key)) {
          recordViolation('Duplicate JSON key');
        }
        if (stack.length == 1 && key == onlyWhenRootField?.key) {
          rootFieldValueStart = skipWhitespace(next + 1);
        }
      }
    }
  }
  if (stack.isNotEmpty) {
    throw const FormatException('Unclosed JSON structure');
  }
  return jsonDecode(source);
}

Map<String, dynamic> strictObject(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> || value.length != keys.length ||
      !keys.every(value.containsKey)) {
    throw const FormatException('Unexpected document fields');
  }
  return value;
}
