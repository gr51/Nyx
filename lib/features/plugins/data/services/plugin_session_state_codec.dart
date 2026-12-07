// 严格映射插件私有字符串状态，约束文档大小、键数量和对应的会话包身份。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/plugin_abi_v2.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';

abstract final class PluginSessionStateCodec {
  static const _maxStateBytes = 64 * 1024;
  // 完成标记独占少量宿主元数据空间，已达上限的插件仍能迁移。
  static const maxBytes = _maxStateBytes + 32;
  static const migrationKey = 'nyx.migration.v1';
  static const _maxStorageKeys = 64;
  static const _maxSettingsKeys = PluginContributionManifest.maxSettingsFields;
  static final _key = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
  // 原生 SDK 以字段名的 SHA-256 生成设置键，设置不挤占普通键配额。
  static final _settingsKey = RegExp(r'^nyx\.settings\.[0-9a-f]{64}$');
  static void validateEntry(String key, String value) {
    if (_key.stringMatch(key) != key || value.length > 8192) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
  }

  static void _validateValues(Map<String, String> values) {
    if (values.length > _maxStorageKeys + _maxSettingsKeys + 1) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    var settingsKeys = 0;
    var migrationKeys = 0;
    for (final entry in values.entries) {
      validateEntry(entry.key, entry.value);
      if (_settingsKey.hasMatch(entry.key)) settingsKeys++;
      if (entry.key == migrationKey) {
        if (entry.value != '1') {
          throw const PluginStateException(PluginStateIssue.corrupt);
        }
        migrationKeys++;
      }
    }
    if (settingsKeys > _maxSettingsKeys ||
        values.length - settingsKeys - migrationKeys > _maxStorageKeys) {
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
      final values = (root['values'] as Map).cast<String, String>();
      _validateValues(values);
      _validateSize(bytes.length, values, scope);
      return Map.unmodifiable(values);
    } on PluginStateException {
      rethrow;
    } catch (_) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
  }

  static Uint8List encode(Map<String, String> values, PluginStateScope scope) {
    _validateValues(values);
    final bytes = _encode(values, scope);
    _validateSize(bytes.length, values, scope);
    return bytes;
  }

  static void _validateSize(
    int length,
    Map<String, String> values,
    PluginStateScope scope,
  ) {
    if (length <= _maxStateBytes) return;
    if (length > maxBytes || !values.containsKey(migrationKey)) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    final state = Map<String, String>.of(values)..remove(migrationKey);
    if (_encode(state, scope).length > _maxStateBytes) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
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
