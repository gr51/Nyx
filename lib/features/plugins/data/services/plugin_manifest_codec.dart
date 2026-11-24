// 严格解析插件清单并校验字段、ABI、有限权限与跨平台安全相对路径。
import 'dart:convert';

import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_manifest.dart';
import '../../domain/models/plugin_package.dart';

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
    if (path.isEmpty || path.length > 240) _fail('path', '插件路径不安全');
    final parts = path.split('/');
    if (parts.length > 12) _fail('path', '插件目录层级过深');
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
      if (bytes.length > 64 * 1024) _fail('manifest', '插件清单过大');
      final text = utf8.decode(bytes);
      _JsonKeys(text).check();
      final value = jsonDecode(text);
      if (value is! Map<String, dynamic>) _fail('manifest', '插件清单必须是对象');
      const requiredKeys = {
        'schemaVersion',
        'abiVersion',
        'id',
        'name',
        'version',
        'entry',
        'capabilities',
      };
      const allowed = {...requiredKeys, 'css', 'assets'};
      if (!requiredKeys.every(value.containsKey) ||
          value.keys.any((key) => !allowed.contains(key))) {
        _fail('manifest', '插件清单包含未知或缺失字段');
      }
      if (value['schemaVersion'] is! int ||
          value['schemaVersion'] != 1 ||
          value['abiVersion'] is! int ||
          value['abiVersion'] != PluginApi.abiVersion) {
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
      checkPath(entry);
      if (!entry.endsWith('.js') && !entry.endsWith('.mjs')) {
        _fail('entry', '插件入口必须是 ESM 文件');
      }
      List<String> paths(String key) {
        if (!value.containsKey(key)) return [];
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
      if (rawCapabilities is! List ||
          rawCapabilities.length > PluginApi.supportedCapabilities.length ||
          rawCapabilities.any((item) => item is! String) ||
          rawCapabilities.toSet().length != rawCapabilities.length) {
        _fail('capability', '插件权限清单无效');
      }
      final capabilities = <PluginCapability>{};
      for (final raw in rawCapabilities) {
        final matches = PluginApi.supportedCapabilities.where(
          (item) => item.id == raw,
        );
        if (matches.isEmpty) _fail('capability', '插件请求未知或暂不支持的权限');
        capabilities.add(matches.single);
      }
      return PluginManifest(
        schemaVersion: 1,
        abiVersion: PluginApi.abiVersion,
        id: id,
        name: name,
        version: version,
        entry: entry,
        css: css,
        assets: assets,
        capabilities: capabilities,
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('manifest', '插件清单不是有效的严格 JSON');
    }
  }

  static Map<String, Object> encode(PluginManifest manifest) => {
    'schemaVersion': manifest.schemaVersion,
    'abiVersion': manifest.abiVersion,
    'id': manifest.id,
    'name': manifest.name,
    'version': manifest.version,
    'entry': manifest.entry,
    'css': manifest.css,
    'assets': manifest.assets,
    'capabilities': manifest.capabilities.map((item) => item.id).toList(),
  };

  static Never _fail(String code, String message) =>
      throw PluginPackageException(code, message);
}

// 在标准 JSON 解码前拒绝重复键和过深结构，避免静默覆盖安全字段。
final class _JsonKeys {
  _JsonKeys(this.text);
  final String text;
  int offset = 0;
  void check() {
    _value(0);
    _space();
    if (offset != text.length) throw const FormatException();
  }

  void _space() {
    while (offset < text.length && ' \t\r\n'.contains(text[offset])) {
      offset++;
    }
  }

  String _string() {
    final start = offset++;
    while (offset < text.length) {
      final char = text[offset++];
      if (char == '\\') {
        offset++;
        continue;
      }
      if (char == '"') {
        return jsonDecode(text.substring(start, offset)) as String;
      }
    }
    throw const FormatException();
  }

  void _value(int depth) {
    if (depth > 32) throw const FormatException();
    _space();
    if (offset >= text.length) throw const FormatException();
    final char = text[offset];
    if (char == '"') {
      _string();
      return;
    }
    if (char == '{' || char == '[') {
      final object = char == '{';
      final end = object ? '}' : ']';
      final keys = <String>{};
      offset++;
      _space();
      if (offset < text.length && text[offset] == end) {
        offset++;
        return;
      }
      while (true) {
        _space();
        if (object) {
          if (offset >= text.length ||
              text[offset] != '"' ||
              !keys.add(_string())) {
            throw const FormatException();
          }
          _space();
          if (offset >= text.length || text[offset++] != ':') {
            throw const FormatException();
          }
        }
        _value(depth + 1);
        _space();
        if (offset >= text.length) throw const FormatException();
        final separator = text[offset++];
        if (separator == end) return;
        if (separator != ',') throw const FormatException();
      }
    }
    final start = offset;
    while (offset < text.length && !',]} \t\r\n'.contains(text[offset])) {
      offset++;
    }
    if (start == offset) throw const FormatException();
    jsonDecode(text.substring(start, offset));
  }
}
