// 限制并冻结 JSONL 的纯 JSON 值，阻止深层、超量、循环或非 JSON 数据进入交换边界。
import '../../domain/models/chat_transfer_failure.dart';

abstract final class StChatWireLimits {
  static const maxBytes = 8 * 1024 * 1024;
  static const maxLineBytes = 2 * 1024 * 1024;
  static const maxMessages = 2049;
  static const maxLines = 4096;
  static const maxDepth = 64;
  static const maxNodesPerRow = 65536;
  static const maxCollectionEntries = 8192;
  static const maxSwipes = 128;
  static const maxNameLength = 4096;
  static const maxTextLength = 512 * 1024;
}

abstract final class StChatWireValue {
  /// JSON equality is independent of a map literal's inferred generic types.
  static bool same(Object? left, Object? right) {
    if (identical(left, right)) {
      return true;
    }
    if (left is Map && right is Map) {
      return left.length == right.length && left.keys.every(
        (key) => right.containsKey(key) && same(left[key], right[key]),
      );
    }
    if (left is List && right is List) {
      if (left.length != right.length) {
        return false;
      }
      for (var index = 0; index < left.length; index++) {
        if (!same(left[index], right[index])) {
          return false;
        }
      }
      return true;
    }
    return left == right;
  }

  /// Copies JSON values only, with limits also applied to programmatic callers.
  static Map<String, Object?> object(Map<String, Object?> value) {
    var nodes = 0;
    var stringUnits = 0;
    Object? freeze(Object? item, int depth) {
      if (++nodes > StChatWireLimits.maxNodesPerRow) {
        fail(ChatTransferIssue.tooLarge);
      }
      if (item is String) {
        stringUnits += item.length;
        if (stringUnits > StChatWireLimits.maxLineBytes) {
          fail(ChatTransferIssue.tooLarge);
        }
        return item;
      }
      if (item == null || item is bool || item is int) {
        return item;
      }
      if (item is double) {
        if (!item.isFinite) {
          fail(ChatTransferIssue.malformed);
        }
        return item;
      }
      if (item is Map) {
        if (depth >= StChatWireLimits.maxDepth) {
          fail(ChatTransferIssue.tooLarge);
        }
        if (item.length > StChatWireLimits.maxCollectionEntries) {
          fail(ChatTransferIssue.tooLarge);
        }
        final result = <String, Object?>{};
        for (final entry in item.entries) {
          final key = entry.key;
          if (key is! String) {
            fail(ChatTransferIssue.malformed);
          }
          freeze(key, depth + 1);
          result[key] = freeze(entry.value, depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      }
      if (item is List) {
        if (depth >= StChatWireLimits.maxDepth ||
            item.length > StChatWireLimits.maxCollectionEntries) {
          fail(ChatTransferIssue.tooLarge);
        }
        return List<Object?>.unmodifiable([
          for (final entry in item) freeze(entry, depth + 1),
        ]);
      }
      fail(ChatTransferIssue.malformed);
    }

    return freeze(value, 0) as Map<String, Object?>;
  }

  static Never fail(ChatTransferIssue issue) => throw ChatTransferFailure(issue);
}
