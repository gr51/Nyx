// 严格映射插件私有字符串状态，约束文档大小、键数量和对应的会话包身份。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/repositories/plugin_session_state_repository.dart';

abstract final class PluginSessionStateCodec {
  static const int? maxBytes = null;
  static const migrationKey = 'nyx.migration.v1';
  static final _key = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
  static void validateEntry(String key, String value) {
    if (_key.stringMatch(key) != key) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
  }

  static void _validateValues(Map<String, String> values) {
    for (final entry in values.entries) {
      validateEntry(entry.key, entry.value);
      if (entry.key == migrationKey && entry.value != '1') {
        throw const PluginStateException(PluginStateIssue.corrupt);
      }
    }
  }

  static Map<String, String> decode(List<int> bytes, PluginStateScope scope) {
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
      final values = (root['values'] as Map).cast<String, String>();
      _validateValues(values);
      return Map.unmodifiable(values);
    } on PluginStateException {
      rethrow;
    } catch (_) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
  }

  static Uint8List encode(Map<String, String> values, PluginStateScope scope) {
    _validateValues(values);
    return _encode(values, scope);
  }

  static Uint8List _encode(
    Map<String, String> values,
    PluginStateScope scope,
  ) => Uint8List.fromList(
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
}
