// 统一校验供应商自定义请求头与请求体参数，并生成不可变且脱敏的请求配置。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';

enum ModelRequestParametersFailureKind {
  tooManyHeaders,
  invalidHeaderName,
  duplicateHeaderName,
  invalidHeaderValue,
  protectedHeader,
  invalidJson,
  extraBodyNotObject,
  extraBodyInvalidValue,
  extraBodyProtectedKey,
  extraBodyTooLarge,
  extraBodyTooDeep,
}

final class ModelRequestParametersFailure implements Exception {
  const ModelRequestParametersFailure(this.kind);

  final ModelRequestParametersFailureKind kind;

  @override
  String toString() => 'ModelRequestParametersFailure(${kind.name})';
}

abstract final class ModelRequestParametersValidation {
  static const maxHeaders = 16;
  static const maxHeaderNameLength = 64;
  static const maxHeaderValueLength = 2048;
  static const maxExtraBodyBytes = 8 * 1024;
  static const maxExtraBodyDepth = 8;
  // Allow indented input while bounding work before decoding it.
  static const maxExtraBodyTextBytes = 64 * 1024;

  static const protectedHeaderNames = {
    'content-type',
    'accept',
    'content-length',
    'host',
    'transfer-encoding',
    'connection',
  };
  static const protectedExtraBodyKeys = {
    'model',
    'messages',
    'stream',
    'contents',
    'system',
    'systemInstruction',
    'system_instruction',
  };

  static final _headerName = RegExp(
    r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$",
  );

  static Map<String, String> normalizeHeaders(Map<String, String> input) {
    if (input.length > maxHeaders) {
      _fail(ModelRequestParametersFailureKind.tooManyHeaders);
    }
    final names = <String>{};
    final output = <String, String>{};
    for (final entry in input.entries) {
      final name = entry.key;
      if (name.isEmpty ||
          name.length > maxHeaderNameLength ||
          _headerName.stringMatch(name) != name) {
        _fail(ModelRequestParametersFailureKind.invalidHeaderName);
      }
      final folded = name.toLowerCase();
      if (!names.add(folded)) {
        _fail(ModelRequestParametersFailureKind.duplicateHeaderName);
      }
      if (protectedHeaderNames.contains(folded)) {
        _fail(ModelRequestParametersFailureKind.protectedHeader);
      }
      final value = entry.value;
      if (value.length > maxHeaderValueLength ||
          value.runes.any((rune) => rune < 0x20 || rune > 0x7e)) {
        _fail(ModelRequestParametersFailureKind.invalidHeaderValue);
      }
      output[name] = value;
    }
    return Map.unmodifiable(output);
  }

  static Map<String, Object?> parseExtraBody(String source) {
    if (source.length > maxExtraBodyTextBytes ||
        utf8.encode(source).length > maxExtraBodyTextBytes) {
      _fail(ModelRequestParametersFailureKind.extraBodyTooLarge);
    }
    var depth = 0;
    var quoted = false, escaped = false;
    for (final char in source.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (char == 92) {
          escaped = true;
        } else if (char == 34) {
          quoted = false;
        }
      } else if (char == 34) {
        quoted = true;
      } else if (char == 123 || char == 91) {
        depth++;
        if (depth > maxExtraBodyDepth) {
          _fail(ModelRequestParametersFailureKind.extraBodyTooDeep);
        }
      } else if (char == 125 || char == 93) {
        depth--;
      }
    }
    final Object? decoded;
    try {
      decoded = decodeStrictJson(
        utf8.encode(source),
        maxBytes: maxExtraBodyTextBytes,
        maxDepth: maxExtraBodyDepth,
      );
    } catch (_) {
      _fail(ModelRequestParametersFailureKind.invalidJson);
    }
    if (decoded is! Map<String, dynamic>) {
      _fail(ModelRequestParametersFailureKind.extraBodyNotObject);
    }
    return normalizeExtraBody(decoded);
  }

  static Map<String, Object?> normalizeExtraBody(Map<String, Object?> input) {
    return _freezeMap(input, 1, _ExtraBodyBudget());
  }

  static Map<String, Object?> _freezeMap(
    Map input,
    int depth,
    _ExtraBodyBudget budget,
  ) {
    if (depth > maxExtraBodyDepth) {
      _fail(ModelRequestParametersFailureKind.extraBodyTooDeep);
    }
    // Count punctuation before allocating any copies of a large collection.
    budget.count(2 + (input.isEmpty ? 0 : input.length * 2 - 1));
    final output = <String, Object?>{};
    for (final entry in input.entries) {
      final key = entry.key;
      if (key is! String) {
        _fail(ModelRequestParametersFailureKind.extraBodyInvalidValue);
      }
      if (depth == 1 && protectedExtraBodyKeys.contains(key)) {
        _fail(ModelRequestParametersFailureKind.extraBodyProtectedKey);
      }
      budget.scalar(key);
      output[key] = _freezeValue(entry.value, depth, budget);
    }
    return Map.unmodifiable(output);
  }

  static Object? _freezeValue(
    Object? value,
    int depth,
    _ExtraBodyBudget budget,
  ) {
    if (value == null || value is String || value is bool) {
      budget.scalar(value);
      return value;
    }
    if (value is num) {
      if (!value.isFinite) {
        _fail(ModelRequestParametersFailureKind.extraBodyInvalidValue);
      }
      budget.scalar(value);
      return value;
    }
    if (value is List) {
      if (depth + 1 > maxExtraBodyDepth) {
        _fail(ModelRequestParametersFailureKind.extraBodyTooDeep);
      }
      budget.count(2 + (value.isEmpty ? 0 : value.length - 1));
      return List<Object?>.unmodifiable([
        for (final item in value) _freezeValue(item, depth + 1, budget),
      ]);
    }
    if (value is Map) {
      return _freezeMap(value, depth + 1, budget);
    }
    _fail(ModelRequestParametersFailureKind.extraBodyInvalidValue);
  }

  static Never _fail(ModelRequestParametersFailureKind kind) =>
      throw ModelRequestParametersFailure(kind);
}

final class _ExtraBodyBudget implements Sink<List<int>> {
  var _bytes = 0;

  void count(int bytes) {
    _bytes += bytes;
    if (_bytes > ModelRequestParametersValidation.maxExtraBodyBytes) {
      throw const ModelRequestParametersFailure(
        ModelRequestParametersFailureKind.extraBodyTooLarge,
      );
    }
  }

  void scalar(Object? value) {
    final encoder = JsonUtf8Encoder().startChunkedConversion(this);
    encoder.add(value);
    encoder.close();
  }

  @override
  void add(List<int> data) => count(data.length);

  @override
  void close() {}
}
