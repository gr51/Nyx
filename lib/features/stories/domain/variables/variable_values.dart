// 校验并冻结有界的变量值树，拒绝循环、非有限数值和非 JSON 值，避免输入泄漏。
import 'dart:convert';

import '../models/chat_session_failure.dart';

final class VariableValues {
  factory VariableValues(Map<String, Object?> values) {
    final budget = _ValueBudget();
    final frozen = budget.freeze(values, 0) as Map<String, Object?>;
    return VariableValues._(frozen, budget.bytes);
  }

  const VariableValues._(this.entries, this.byteLength);

  static const maxDepth = 16;
  static const maxNodes = 8192;
  static const maxCollectionLength = 1024;
  static const maxKeyLength = 256;
  static const maxStringLength = 64 * 1024;
  static const maxBytes = 256 * 1024;

  final Map<String, Object?> entries;
  final int byteLength;

  static void checkKey(String key) {
    if (key.length > maxKeyLength) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (key.isEmpty ||
        const {'__proto__', 'constructor', 'prototype'}.contains(key) ||
        key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
  }

  @override
  String toString() => 'VariableValues(<redacted>)';
}

final class _ValueBudget {
  var bytes = 0;
  var nodes = 0;
  final _active = Set<Object>.identity();

  void _add(int count) {
    bytes += count;
    if (bytes > VariableValues.maxBytes) {
      _limit();
    }
  }

  Object? freeze(Object? value, int depth) {
    if (depth > VariableValues.maxDepth || ++nodes > VariableValues.maxNodes) {
      _limit();
    }
    if (value == null || value is bool) {
      _add(value == null ? 4 : value == true ? 4 : 5);
      return value;
    }
    if (value is String) {
      if (value.length > VariableValues.maxStringLength) {
        _limit();
      }
      _add(utf8.encode(jsonEncode(value)).length);
      return value;
    }
    if (value is int) {
      _add(value.toString().length);
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        _invalid();
      }
      _add(value.toString().length);
      return value;
    }
    if (value is Map<Object?, Object?>) {
      if (value.length > VariableValues.maxCollectionLength) {
        _limit();
      }
      if (!_active.add(value)) {
        _invalid();
      }
      _add(2 + (value.isEmpty ? 0 : value.length - 1));
      try {
        final result = <String, Object?>{};
        for (final entry in value.entries) {
          final Object? key = entry.key;
          if (key is! String || result.containsKey(key)) {
            _invalid();
          }
          VariableValues.checkKey(key);
          _add(utf8.encode(jsonEncode(key)).length + 1);
          result[key] = freeze(entry.value, depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      } finally {
        _active.remove(value);
      }
    }
    if (value is List<Object?>) {
      if (value.length > VariableValues.maxCollectionLength) {
        _limit();
      }
      if (!_active.add(value)) {
        _invalid();
      }
      _add(2 + (value.isEmpty ? 0 : value.length - 1));
      try {
        return List<Object?>.unmodifiable([
          for (final child in value) freeze(child, depth + 1),
        ]);
      } finally {
        _active.remove(value);
      }
    }
    _invalid();
  }

  Never _limit() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);

  Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
