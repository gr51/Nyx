// 统一校验插件播种账本与启用覆盖，供安装迁移和备份恢复共用。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/plugin_package.dart';
import 'plugin_manifest_codec.dart';

abstract final class PluginInstallationStateCodec {
  static const directoryName = 'plugin-state-v1';
  static const maxBytes = 1024 * 1024 * 1024;
  static const seedFilename = 'bundled-seed.json';
  static const overridesFilename = 'enabled-overrides.json';
  static const legacyOverridesFilename = 'builtin-plugin-overrides.json';
  static const legacyInstalledFilename = 'builtin-plugin-installed.json';

  // 固定为旧原生目录已提供过的 ID；后续新增随包插件不进入历史卸载集合。
  static const legacyBundledIds = <String>{
    'nyx-tavern-format',
    'nyx-tavern-helper',
    'nyx-tavern-mvu',
    'nyx_opening_selector',
    'nyx_roster_selector',
    'nyx_status_hud',
    'nyx-phone',
    'dynamic-story-events-native',
  };

  static Set<String> decodeIds(Object? value) {
    if (value is! List ||
        value.any((id) => id is! String || !PluginManifestCodec.validId(id))) {
      _invalid();
    }
    final ids = value.cast<String>().toSet();
    if (ids.length != value.length) _invalid();
    return Set.unmodifiable(ids);
  }

  static Set<String> decodeSeed(List<int> bytes) {
    try {
      final value = strictObject(
        decodeStrictJson(bytes, maxBytes: maxBytes),
        {'version', 'legacyMigrated', 'processed'},
      );
      if (value.length != 3 ||
          value['version'] is! int ||
          value['version'] != 1 ||
          value['legacyMigrated'] != true) {
        _invalid();
      }
      return decodeIds(value['processed']);
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _invalid();
    }
  }

  static List<int> encodeSeed(Iterable<String> processed) {
    final ids = decodeIds(processed.toList()).toList()..sort();
    return utf8.encode(jsonEncode({
      'version': 1,
      'legacyMigrated': true,
      'processed': ids,
    }));
  }

  static Map<String, bool> decodeOverrides(List<int> bytes) {
    try {
      final value = decodeStrictJson(bytes, maxBytes: maxBytes);
      if (value is! Map<String, dynamic> ||
          value.entries.any((entry) =>
              !PluginManifestCodec.validId(entry.key) || entry.value is! bool)) {
        _invalid();
      }
      return Map.unmodifiable(value.cast<String, bool>());
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _invalid();
    }
  }

  static List<int> encodeOverrides(Map<String, bool> values) {
    if (values.keys.any((id) => !PluginManifestCodec.validId(id))) _invalid();
    final ids = values.keys.toList()..sort();
    return utf8.encode(jsonEncode({for (final id in ids) id: values[id]}));
  }

  static Never _invalid() => throw const PluginPackageException(
    'installation_state',
    '插件安装状态无效，请从备份恢复后重试',
  );
}
