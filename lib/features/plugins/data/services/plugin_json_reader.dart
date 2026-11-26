// 在标准 JSON 解码前拒绝重复键和过深结构，避免静默覆盖安全字段。
import 'dart:convert';

final class PluginJsonReader {
  PluginJsonReader(this.text);
  final String text;
  int offset = 0;
  void check() {
    _value(0);
    _space();
    if (offset != text.length) {
      throw const FormatException();
    }
  }

  void _space() {
    while (offset < text.length && ' \t\r\n'.contains(text[offset])) {
      offset++;
    }
  }

  String _string() {
    final start = offset++;
    while (offset < text.length) {
      final char = text[offset++];
      if (char == '\\') {
        offset++;
        continue;
      }
      if (char == '"') {
        return jsonDecode(text.substring(start, offset)) as String;
      }
    }
    throw const FormatException();
  }

  void _value(int depth) {
    if (depth > 32) {
      throw const FormatException();
    }
    _space();
    if (offset >= text.length) {
      throw const FormatException();
    }
    final char = text[offset];
    if (char == '"') {
      _string();
      return;
    }
    if (char == '{' || char == '[') {
      final object = char == '{';
      final end = object ? '}' : ']';
      final keys = <String>{};
      offset++;
      _space();
      if (offset < text.length && text[offset] == end) {
        offset++;
        return;
      }
      while (true) {
        _space();
        if (object) {
          if (offset >= text.length ||
              text[offset] != '"' ||
              !keys.add(_string())) {
            throw const FormatException();
          }
          _space();
          if (offset >= text.length || text[offset++] != ':') {
            throw const FormatException();
          }
        }
        _value(depth + 1);
        _space();
        if (offset >= text.length) {
          throw const FormatException();
        }
        final separator = text[offset++];
        if (separator == end) {
          return;
        }
        if (separator != ',') {
          throw const FormatException();
        }
      }
    }
    final start = offset;
    while (offset < text.length && !',]} \t\r\n'.contains(text[offset])) {
      offset++;
    }
    if (start == offset) {
      throw const FormatException();
    }
    jsonDecode(text.substring(start, offset));
  }
}
