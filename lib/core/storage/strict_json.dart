// 在解码前拒绝重复对象键与过深嵌套，供严格版本文档复用。
import 'dart:convert';

Object? decodeStrictJson(List<int> bytes, {required int maxBytes, int maxDepth = 16}) {
  if (bytes.isEmpty || bytes.length > maxBytes) {
    throw const FormatException('Invalid document size');
  }
  final source = utf8.decode(bytes);
  final stack = <Set<String>?>[];
  var i = 0;
  while (i < source.length) {
    final char = source[i++];
    if (char == '{' || char == '[') {
      stack.add(char == '{' ? <String>{} : null);
      if (stack.length > maxDepth) {
        throw const FormatException('Document nesting limit');
      }
    } else if (char == '}' || char == ']') {
      if (stack.isEmpty || (stack.last == null) != (char == ']')) {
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
      var next = i;
      while (next < source.length && ' \t\r\n'.contains(source[next])) {
        next++;
      }
      if (next < source.length && source[next] == ':') {
        if (stack.isEmpty || stack.last == null ||
            !stack.last!.add(jsonDecode(source.substring(start, i)) as String)) {
          throw const FormatException('Duplicate JSON key');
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
