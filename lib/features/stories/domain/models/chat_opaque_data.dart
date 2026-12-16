// 冻结并限制消息和变量携带的不透明结构化数据，避免可变引用及无界输入。
import 'dart:convert';

import 'chat_import_source.dart';
import 'chat_session_failure.dart';

abstract final class ChatOpaqueData {
  static const maxDepth = 24;
  static const maxKeys = 4096;
  static const maxNodes = 16384;
  static const maxBytes = 256 * 1024;
  static const maxStreamBytes = 2 * 1024 * 1024;

  static Map<String, Object?> freeze(
    Map<String, Object?> value, {
    bool allowImportSource = false,
  }) {
    final budget = _DataBudget();
    final source = allowImportSource ? ChatImportSource.envelope(value) : null;
    final frozenSource = source == null
        ? null
        : ChatImportSource.freeze(source);
    final result = budget.freeze(
      source == null ? value : ChatImportSource.publicData(value),
      0,
    ) as Map<String, Object?>;
    return source == null
        ? result
        : Map<String, Object?>.unmodifiable({
            ...result,
            ChatImportSource.key: frozenSource,
          });
  }

  static void checkTotal(
    Iterable<Map<String, Object?>> values, {
    Iterable<Map<String, Object?>> sourceValues = const [],
  }) {
    final budget = _DataBudget(
      byteLimit: maxStreamBytes,
      keyLimit: maxKeys * 16,
      nodeLimit: maxNodes * 16,
    );
    for (final value in values) {
      budget.freeze(value, 0);
    }
    var sourceBytes = 0;
    for (final value in sourceValues) {
      budget.freeze(ChatImportSource.publicData(value), 0);
      final source = ChatImportSource.envelope(value);
      if (source != null) {
        sourceBytes += utf8.encode(jsonEncode(source)).length;
        if (sourceBytes > ChatImportSource.maxStreamBytes) {
          throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
        }
      }
    }
  }
}

final class _DataBudget {
  _DataBudget({
    this.byteLimit = ChatOpaqueData.maxBytes,
    this.keyLimit = ChatOpaqueData.maxKeys,
    this.nodeLimit = ChatOpaqueData.maxNodes,
  });

  final int byteLimit;
  final int keyLimit;
  final int nodeLimit;
  int keys = 0;
  int nodes = 0;
  int bytes = 0;

  Object? freeze(Object? value, int depth) {
    if (depth > ChatOpaqueData.maxDepth || ++nodes > nodeLimit) {
      _tooLarge();
    }
    if (value is Map<String, Object?>) {
      keys += value.length;
      if (keys > keyLimit) {
        _tooLarge();
      }
      _count(2 + (value.isEmpty ? 0 : value.length - 1));
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        _string(entry.key);
        _count(1);
        result[entry.key] = freeze(entry.value, depth + 1);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    if (value is List) {
      if (value.length > ChatOpaqueData.maxNodes) {
        _tooLarge();
      }
      _count(2 + (value.isEmpty ? 0 : value.length - 1));
      return List<Object?>.unmodifiable([
        for (final item in value) freeze(item, depth + 1),
      ]);
    }
    if (value is String) {
      _string(value);
    } else if (value == null ||
        value is bool ||
        value is int ||
        (value is double && value.isFinite)) {
      _count(jsonEncode(value).length);
    } else {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    return value;
  }

  void _string(String value) {
    // Reject before encoding, then count JSON escapes and UTF-8 exactly.
    if (value.length > ChatOpaqueData.maxBytes) {
      _tooLarge();
    }
    _count(utf8.encode(jsonEncode(value)).length);
  }

  void _count(int count) {
    bytes += count;
    if (bytes > byteLimit) {
      _tooLarge();
    }
  }

  Never _tooLarge() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
}
