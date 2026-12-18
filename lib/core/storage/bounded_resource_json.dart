// 有界检查资源 JSON 的嵌套与集合数量，拒绝重复键及非有限数值，避免往返时静默丢失数据。
import 'dart:convert';

final class ResourceJsonLimit implements Exception {
  const ResourceJsonLimit();
}

/// Keeps semantic numeric failures distinguishable without exposing input.
final class ResourceJsonNonFinite extends FormatException {
  const ResourceJsonNonFinite() : super();
}

Object? decodeBoundedResourceJson(
  String source, {
  required int maxDepth,
  int? maxItems,
}) {
  try {
    _JsonShapeCheck(source, maxDepth, maxItems).check();
    return jsonDecode(source);
  } on ResourceJsonNonFinite {
    rethrow;
  } on FormatException {
    // jsonDecode's exceptions may carry the complete input text.
    throw const FormatException();
  }
}

/// A bounded structural pass catches duplicate object keys before jsonDecode
/// could silently discard them. jsonDecode still owns full JSON syntax checks.
final class _JsonShapeCheck {
  _JsonShapeCheck(this.source, this.maxDepth, this.maxItems);
  final int maxDepth;
  final int? maxItems;
  final String source;
  int offset = 0;
  void check() {
    _value(0);
    _space();
    if (offset != source.length) {
      throw const FormatException();
    }
  }

  void _space() {
    while (offset < source.length &&
        [9, 10, 13, 32].contains(source.codeUnitAt(offset))) {
      offset++;
    }
  }

  bool _take(String token) {
    _space();
    if (source.startsWith(token, offset)) {
      offset += token.length;
      return true;
    }
    return false;
  }

  void _need(String token) {
    if (!_take(token)) {
      throw const FormatException();
    }
  }

  String jsonString() {
    _space();
    final start = offset;
    _need('"');
    while (offset < source.length) {
      final character = source.codeUnitAt(offset++);
      if (character == 92) {
        offset++;
      } else if (character == 34) {
        return jsonDecode(source.substring(start, offset)) as String;
      }
    }
    throw const FormatException();
  }

  void _count(int count) {
    final limit = maxItems;
    if (limit != null && count > limit) {
      throw const ResourceJsonLimit();
    }
  }

  void _value(int depth) {
    if (depth > maxDepth) {
      throw const ResourceJsonLimit();
    }
    _space();
    if (_take('{')) {
      final keys = <String>{};
      if (_take('}')) {
        return;
      }
      do {
        if (!keys.add(jsonString())) {
          throw const FormatException();
        }
        _count(keys.length);
        _need(':');
        _value(depth + 1);
      } while (_take(','));
      _need('}');
    } else if (_take('[')) {
      if (_take(']')) {
        return;
      }
      var count = 0;
      do {
        _count(++count);
        _value(depth + 1);
      } while (_take(','));
      _need(']');
    } else if (offset < source.length && source.codeUnitAt(offset) == 34) {
      jsonString();
    } else {
      final start = offset;
      while (offset < source.length &&
          ![9, 10, 13, 32, 44, 93, 125].contains(source.codeUnitAt(offset))) {
        offset++;
      }
      if (offset == start) {
        throw const FormatException();
      }
      final scalar = jsonDecode(source.substring(start, offset));
      if (scalar is num && !scalar.isFinite) {
        throw const ResourceJsonNonFinite();
      }
    }
  }
}
