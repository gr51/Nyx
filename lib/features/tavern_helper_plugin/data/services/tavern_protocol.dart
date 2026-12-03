// 定义酒馆兼容原生请求的严格 JSON 边界、错误分类和资源上限。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';

enum TavernError { denied, stale, invalid, unavailable, limit }

final class TavernFailure implements Exception {
  const TavernFailure(this.code);
  final TavernError code;

  @override
  String toString() => 'TavernFailure(${code.name}, <redacted>)';
}

abstract final class TavernProtocol {
  static const abi = 1;
  static const maxBytes = 256 * 1024;
  static const maxPending = 16;
  static const maxOperations = 4096;
  static const timeout = Duration(seconds: 10);
  static const features = <String>{
    'state.v1', 'chat.read.v1', 'chat.messages.read.v1', 'chat.write.v1', 'vars.v1', 'events.v1',
    'resources.read.v1', 'macros.read.v1', 'slash.read.v1', 'helper.version.v1',
  };
  // 精确方法表；只读授权绝不覆盖同前缀的写入、注册或生成方法。
  static const methodFeatures = <String, String>{
    'session.state': 'state.v1',
    'state.snapshot': 'chat.read.v1', 'state.reset': 'chat.read.v1',
    'state.flush': 'vars.v1', 'chat.get': 'chat.read.v1',
    'chat.messages.get': 'chat.messages.read.v1',
    'chat.messages.last': 'chat.messages.read.v1',
    'chat.messages.set': 'chat.write.v1', 'chat.messages.create': 'chat.write.v1',
    'chat.messages.delete': 'chat.write.v1', 'chat.messages.rotate': 'chat.write.v1',
    'vars.get': 'vars.v1', 'vars.set': 'vars.v1',
    'events.subscribe': 'events.v1', 'events.unsubscribe': 'events.v1',
    'events.emit': 'events.v1', 'events.emitAndWait': 'events.v1',
    'resource.snapshot': 'resources.read.v1',
    'worldbook.names': 'resources.read.v1',
    'worldbook.entries': 'resources.read.v1',
    'worldbook.document': 'resources.read.v1',
    'worldbook.chatName': 'resources.read.v1',
    'character.get': 'resources.read.v1', 'persona.get': 'resources.read.v1',
    'preset.get': 'resources.read.v1', 'session.resources': 'resources.read.v1',
    'macro.substitute': 'macros.read.v1', 'slash.trigger': 'slash.read.v1',
    'helper.version': 'helper.version.v1',
  };
  static const messageMethods = <String>{
    'chat.messages.get', 'chat.messages.last',
    'chat.messages.set', 'chat.messages.create',
    'chat.messages.delete', 'chat.messages.rotate',
  };
  static const readMethods = <String>{
    'session.state', 'resource.snapshot', 'worldbook.names',
    'worldbook.entries', 'worldbook.document', 'worldbook.chatName', 'character.get',
    'persona.get', 'preset.get', 'session.resources', 'macro.substitute',
    'slash.trigger', 'helper.version',
  };

  static bool validFeatures(Set<String> value) => value.contains('state.v1') &&
      features.containsAll(value) &&
      (!value.contains('chat.messages.read.v1') || value.contains('chat.read.v1')) &&
      (!value.contains('chat.write.v1') || value.contains('chat.messages.read.v1')) &&
      (!value.contains('vars.v1') || value.contains('chat.read.v1')) &&
      (!value.contains('macros.read.v1') || value.contains('resources.read.v1')) &&
      (!value.contains('slash.read.v1') || value.contains('macros.read.v1'));

  static Set<String> supportedSubset(Set<String> value) {
    final result = value.intersection(features);
    if (!result.contains('state.v1')) result.remove('chat.read.v1');
    if (!result.contains('chat.read.v1')) {
      result.remove('chat.messages.read.v1');
      result.remove('chat.write.v1');
      result.remove('vars.v1');
    }
    if (!result.contains('chat.messages.read.v1')) {
      result.remove('chat.write.v1');
    }
    if (!result.contains('resources.read.v1')) result.remove('macros.read.v1');
    if (!result.contains('macros.read.v1')) result.remove('slash.read.v1');
    return result;
  }
  static final token = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');
  static const events = <String>{
    'message_sent', 'generation_started', 'stream_token_received',
    'message_received', 'character_message_rendered',
    'generation_ended', 'generation_stopped',
  };

  static Never fail(TavernError code) => throw TavernFailure(code);

  static void keys(Map<String, Object?> value, Set<String> expected) {
    if (value.length != expected.length || !expected.every(value.containsKey)) {
      fail(TavernError.invalid);
    }
  }

  /// 仅接受 JSON 值；限制深度、总节点数、键、字符串和编码后的字节数。
  static Object? copyJson(Object? value) {
    var nodes = 0;
    var bytes = 0;
    void addBytes(int count) {
      bytes += count;
      if (bytes > maxBytes) {
        fail(TavernError.limit);
      }
    }

    void addString(String text) {
      addBytes(utf8.encode(jsonEncode(text)).length);
    }

    Object? visit(Object? item, int depth) {
      if (++nodes > 16384 || depth > 24) {
        fail(TavernError.limit);
      }
      if (item == null || item is bool) {
        addBytes(item == false ? 5 : 4);
        return item;
      }
      if (item is num) {
        if (!item.isFinite || item.abs() > 9007199254740991) {
          fail(TavernError.invalid);
        }
        final normalized = item == item.truncateToDouble() ? item.toInt() : item;
        addBytes(jsonEncode(normalized).length);
        return normalized;
      }
      if (item is String) {
        // 与原生 CompatibilityScriptProtocol.MAX_BYTES 保持一致；总字节预算
        // 仍由下方统一校验，单个字符串不能独占更小的私有上限。
        if (item.length > maxBytes) {
          fail(TavernError.limit);
        }
        addString(item);
        return item;
      }
      if (item is List) {
        if (item.length > 2048) {
          fail(TavernError.limit);
        }
        addBytes(2 + (item.isEmpty ? 0 : item.length - 1));
        return List<Object?>.unmodifiable(item.map((entry) => visit(entry, depth + 1)));
      }
      if (item is Map<String, Object?>) {
        if (item.length > 1024) {
          fail(TavernError.limit);
        }
        addBytes(2 + (item.isEmpty ? 0 : item.length * 2 - 1));
        final result = <String, Object?>{};
        for (final key in item.keys.toList()..sort()) {
          if (key.isEmpty || key.length > 128 ||
              const {'__proto__', 'prototype', 'constructor'}.contains(key)) {
            fail(TavernError.invalid);
          }
          addString(key);
          result[key] = visit(item[key], depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      }
      fail(TavernError.invalid);
    }

    final result = visit(value, 0);
    if (utf8.encode(jsonEncode(result)).length > maxBytes) {
      fail(TavernError.limit);
    }
    return result;
  }

  static Map<String, Object?> object(Object? value) {
    if (value is! Map<String, Object?>) {
      fail(TavernError.invalid);
    }
    return copyJson(value) as Map<String, Object?>;
  }

  static Map<String, Object?> decode(String raw) {
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) {
      fail(TavernError.limit);
    }
    try {
      return object(decodeStrictJsonText(raw, maxDepth: 24, maxNodes: 16384));
    } on TavernFailure {
      rethrow;
    } catch (_) {
      fail(TavernError.invalid);
    }
  }

  static String encode(Object? value) => jsonEncode(copyJson(value));
  static bool revision(Object? value) => value is int && value >= 0 && value <= 9007199254740991;
  static bool eventName(Object? value) => value is String &&
      (events.contains(value) ||
          (value.startsWith('th:') && token.hasMatch(value.substring(3))));
}
