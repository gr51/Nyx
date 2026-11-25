// 严格映射插件私有字符串状态，约束文档大小、键数量和对应的会话包身份。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/repositories/plugin_session_state_repository.dart';

abstract final class PluginSessionStateCodec {
  static const maxBytes = 64 * 1024;
  static const maxKeys = 64;
  static final _key = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
  static void validateEntry(String key, String value) {
    if (_key.stringMatch(key) != key || value.length > 8192) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
  }

  static Map<String, String> decode(List<int> bytes, PluginStateScope scope) {
    if (bytes.length > maxBytes) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    try {
      final root = jsonDecode(utf8.decode(bytes));
      if (root is! Map ||
          root.length != 5 ||
          root['version'] is! int ||
          root['version'] != 1 ||
          root['sessionId'] != scope.sessionId ||
          root['pluginId'] != scope.pluginId ||
          root['digest'] != scope.digest ||
          root['values'] is! Map) {
        throw const FormatException();
      }
      final raw = root['values'] as Map;
      if (raw.length > maxKeys) {
        throw const PluginStateException(PluginStateIssue.limit);
      }
      final result = <String, String>{};
      for (final entry in raw.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException();
        }
        validateEntry(entry.key as String, entry.value as String);
        result[entry.key as String] = entry.value as String;
      }
      return Map.unmodifiable(result);
    } on PluginStateException {
      rethrow;
    } catch (_) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
  }

  static Uint8List encode(Map<String, String> values, PluginStateScope scope) {
    if (values.length > maxKeys) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    for (final entry in values.entries) {
      validateEntry(entry.key, entry.value);
    }
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'version': 1,
          'sessionId': scope.sessionId,
          'pluginId': scope.pluginId,
          'digest': scope.digest,
          'values': values,
        }),
      ),
    );
    if (bytes.length > maxBytes) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    return bytes;
  }
}
