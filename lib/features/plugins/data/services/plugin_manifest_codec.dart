// 严格解析插件清单并校验字段、ABI、有限权限与跨平台安全相对路径。
import 'dart:convert';

import '../../domain/models/plugin_abi_v2.dart';
import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_manifest.dart';
import '../../domain/models/plugin_package.dart';
import '../../../../core/storage/strict_json.dart';

abstract final class PluginManifestCodec {
  static final _id = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _segment = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$');
  static final _version = RegExp(
    r'^\d{1,5}\.\d{1,5}\.\d{1,5}(?:-[A-Za-z0-9.-]{1,32})?$',
  );

  static bool validId(String id) =>
      _id.hasMatch(id) &&
      !const {'con', 'prn', 'aux', 'nul'}.contains(id) &&
      !RegExp(r'^(com|lpt)[1-9]$').hasMatch(id);
  static bool validDigest(String digest) =>
      RegExp(r'^[a-f0-9]{64}$').hasMatch(digest);

  static void checkPath(String path) {
    if (path.isEmpty || path.length > 240) {
      _fail('path', '插件路径不安全');
    }
    final parts = path.split('/');
    if (parts.length > 12) {
      _fail('path', '插件目录层级过深');
    }
    for (final part in parts) {
      final base = part.split('.').first.toUpperCase();
      if (!_segment.hasMatch(part) ||
          part.endsWith('.') ||
          const {'CON', 'PRN', 'AUX', 'NUL'}.contains(base) ||
          RegExp(r'^(COM|LPT)[1-9]$').hasMatch(base)) {
        _fail('path', '插件路径不安全');
      }
    }
  }

  static PluginManifest decode(List<int> bytes) {
    try {
      if (bytes.length > 64 * 1024) {
        _fail('manifest', '插件清单过大');
      }
      final text = utf8.decode(bytes);
      final value = decodeStrictJsonText(text, maxDepth: 32);
      if (value is! Map<String, dynamic>) {
        _fail('manifest', '插件清单必须是对象');
      }
      const requiredKeys = {
        'schemaVersion',
        'abiVersion',
        'id',
        'name',
        'version',
        'entry',
        'capabilities',
      };
      const commonOptional = {'css', 'assets'};
      const abiV2Optional = {
        'minAppVersion',
        'contributions',
        'slots',
        'settingsSchema',
      };
      final abiVersion = value['abiVersion'];
      final allowed = {
        ...requiredKeys,
        ...commonOptional,
        if (abiVersion == PluginApi.abiVersionV2) ...abiV2Optional,
      };
      if (!requiredKeys.every(value.containsKey) ||
          value.keys.any((key) => !allowed.contains(key))) {
        _fail('manifest', '插件清单包含未知或缺失字段');
      }
      if (value['schemaVersion'] is! int ||
          value['schemaVersion'] != 1 ||
          abiVersion is! int ||
          !{
            PluginApi.abiVersion,
            PluginApi.abiVersionV2,
          }.contains(abiVersion)) {
        _fail('abi', '不支持此插件清单或 ABI 版本');
      }
      String string(String key, int max) {
        final item = value[key];
        if (item is! String ||
            item.trim().isEmpty ||
            item.length > max ||
            item.runes.any((rune) => rune < 32 || rune == 127)) {
          _fail('manifest', '插件清单字段 $key 无效');
        }
        return item;
      }

      final id = string('id', 64);
      final name = string('name', 120);
      final version = string('version', 64);
      final entry = string('entry', 240);
      if (!validId(id) || !_version.hasMatch(version)) {
        _fail('manifest', '插件 ID 或版本无效');
      }
      final rawMinAppVersion = value['minAppVersion'];
      if (value.containsKey('minAppVersion') &&
          (rawMinAppVersion is! String ||
              !_version.hasMatch(rawMinAppVersion))) {
        _fail('manifest', '插件最低应用版本无效');
      }
      checkPath(entry);
      if (!entry.endsWith('.js') && !entry.endsWith('.mjs')) {
        _fail('entry', '插件入口必须是 ESM 文件');
      }
      List<String> paths(String key) {
        if (!value.containsKey(key)) {
          return [];
        }
        final items = value[key];
        if (items is! List ||
            items.length > 256 ||
            items.any((item) => item is! String)) {
          _fail('manifest', '插件清单字段 $key 无效');
        }
        final result = items.cast<String>();
        if (result.toSet().length != result.length) {
          _fail('manifest', '清单存在重复路径');
        }
        for (final path in result) {
          checkPath(path);
        }
        return result;
      }

      final css = paths('css');
      if (css.any((path) => !path.endsWith('.css'))) {
        _fail('manifest', '样式必须是 CSS 文件');
      }
      final assets = paths('assets');
      if (assets.any((path) => !path.startsWith('assets/'))) {
        _fail('manifest', '素材必须位于 assets 目录');
      }
      final rawCapabilities = value['capabilities'];
      final supportedCapabilities = PluginApi.supportedCapabilitiesForAbi(
        abiVersion,
      );
      if (rawCapabilities is! List ||
          rawCapabilities.length > supportedCapabilities.length ||
          rawCapabilities.any((item) => item is! String) ||
          rawCapabilities.toSet().length != rawCapabilities.length) {
        _fail('capability', '插件权限清单无效');
      }
      final capabilities = <PluginCapability>{};
      for (final raw in rawCapabilities) {
        final matches = supportedCapabilities.where((item) => item.id == raw);
        if (matches.isEmpty) {
          _fail('capability', '插件请求未知或暂不支持的权限');
        }
        capabilities.add(matches.single);
      }
      if (capabilities.contains(PluginCapability.chatGenerate) &&
          !capabilities.contains(PluginCapability.uiRender)) {
        _fail('capability', '请求生成的插件必须提供可见界面');
      }
      final contributions = _contributions(value);
      return PluginManifest(
        schemaVersion: 1,
        abiVersion: abiVersion,
        id: id,
        name: name,
        version: version,
        entry: entry,
        minAppVersion: rawMinAppVersion as String?,
        css: css,
        assets: assets,
        capabilities: capabilities,
        contributions: contributions,
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('manifest', '插件清单不是有效的严格 JSON');
    }
  }

  static Map<String, Object?> encode(PluginManifest manifest) => {
    'schemaVersion': manifest.schemaVersion,
    'abiVersion': manifest.abiVersion,
    'id': manifest.id,
    'name': manifest.name,
    'version': manifest.version,
    if (manifest.minAppVersion != null) 'minAppVersion': manifest.minAppVersion,
    'entry': manifest.entry,
    'css': manifest.css,
    'assets': manifest.assets,
    'capabilities': manifest.capabilities.map((item) => item.id).toList(),
    if (manifest.contributions != null) 'contributions': manifest.contributions,
  };

  static Map<String, Object?>? _contributions(Map<String, dynamic> value) {
    if (!value.containsKey('contributions') &&
        !value.containsKey('slots') &&
        !value.containsKey('settingsSchema')) {
      return null;
    }
    if (value.containsKey('contributions') &&
        (value.containsKey('slots') || value.containsKey('settingsSchema'))) {
      _fail('manifest', 'contributions 不得与顶层槽位字段同时声明');
    }
    final Object? raw = value.containsKey('contributions')
        ? value['contributions']
        : {
            if (value.containsKey('slots')) 'slots': value['slots'],
            if (value.containsKey('settingsSchema'))
              'settingsSchema': value['settingsSchema'],
          };
    if (raw is! Map<String, dynamic> ||
        raw.keys.any(
          (key) => !const {
            'slots',
            'settingsSchema',
            'permissions',
            'dependencies',
          }.contains(key),
        ) ||
        raw.values.any((item) => item == null)) {
      _fail('manifest', '插件贡献清单无效');
    }
    final rawSlots = raw['slots'];
    if (rawSlots is List &&
        (rawSlots.length > PluginSlotId.values.length ||
            rawSlots.toSet().length != rawSlots.length)) {
      _fail('manifest', '插件槽位清单无效');
    }
    final rawSchema = raw['settingsSchema'];
    if (rawSchema is List && rawSchema.length > 128) {
      _fail('manifest', '插件设置字段过多');
    }
    final rawPermissions = raw['permissions'];
    if (rawPermissions is List &&
        (rawPermissions.length > PluginCapability.values.length ||
            rawPermissions.toSet().length != rawPermissions.length)) {
      _fail('manifest', '插件权限贡献无效');
    }
    try {
      return PluginContributionManifest.fromJson(raw).toJson();
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('manifest', '插件贡献清单无效');
    }
  }

  static Never _fail(String code, String message) =>
      throw PluginPackageException(code, message);
}
