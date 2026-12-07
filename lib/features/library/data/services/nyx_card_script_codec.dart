// 严格校验原生卡脚本描述、独立 native 路径与插件 ABI v2 贡献清单。
import 'dart:convert';

import '../../domain/models/nyx_card_script_blueprint.dart';
import '../../../plugins/data/services/plugin_manifest_codec.dart';
import '../../../plugins/data/services/plugin_package_limits.dart';
import '../../../plugins/domain/models/plugin_package.dart';

abstract final class NyxCardScriptCodec {
  static const limits = PluginPackageLimits();
  static const _keys = {'entry', 'css', 'files', 'contributions'};

  static NyxCardScriptBlueprint decode(Object? raw) {
    try {
      if (raw is! Map<String, Object?> ||
          !raw.containsKey('entry') ||
          !raw.containsKey('files') ||
          raw.keys.any((key) => !_keys.contains(key))) {
        _invalid();
      }
      final entry = raw['entry'];
      if (entry is! String ||
          !(entry.endsWith('.js') || entry.endsWith('.mjs'))) {
        _invalid();
      }
      final files = _paths(raw['files']);
      final css = raw.containsKey('css') ? _paths(raw['css']) : <String>[];
      if (files.isEmpty ||
          !files.contains(entry) ||
          css.any((path) => !path.endsWith('.css') || !files.contains(path))) {
        _invalid();
      }
      final folded = files.map((path) => path.toLowerCase()).toSet();
      for (final path in folded) {
        var separator = path.indexOf('/');
        while (separator >= 0) {
          if (folded.contains(path.substring(0, separator))) _invalid();
          separator = path.indexOf('/', separator + 1);
        }
      }
      // 复用当前插件清单对槽位、设置、权限和依赖的唯一校验契约。
      final manifest = PluginManifestCodec.decode(utf8.encode(jsonEncode({
        'schemaVersion': 1,
        'abiVersion': 2,
        'id': 'nyxcard-script',
        'name': 'NyxCard script',
        'version': '1.0.0',
        'entry': entry,
        'css': css,
        'capabilities': <String>[],
        if (raw.containsKey('contributions'))
          'contributions': raw['contributions'],
      })));
      return NyxCardScriptBlueprint(
        entry: entry,
        css: css,
        files: files,
        contributions: manifest.contributions,
      );
    } on PluginPackageException {
      _invalid();
    }
  }

  static Map<String, Object?> encode(NyxCardScriptBlueprint script) =>
      decode(script.toJson()).toJson();

  static void checkPath(String path) {
    try {
      PluginManifestCodec.checkPath(path);
    } on PluginPackageException {
      _invalid();
    }
    // 执行域也可携带 JSON、WASM 等数据文件；安全边界由路径、声明全集和资源预算建立。
    if (!path.startsWith('native/')) _invalid();
  }

  static List<String> _paths(Object? raw) {
    if (raw is! List<Object?> ||
        (limits.fileCount != null && raw.length > limits.fileCount!) ||
        raw.any((path) => path is! String)) {
      _invalid();
    }
    final paths = raw.cast<String>();
    if (paths.map((path) => path.toLowerCase()).toSet().length != paths.length) {
      _invalid();
    }
    for (final path in paths) {
      checkPath(path);
    }
    return paths;
  }

  static Never _invalid() =>
      throw const FormatException('原生卡脚本声明或执行域路径无效');
}
