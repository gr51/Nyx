// 有界解析外部 ST 清单并核对本地引用，仅向领域层输出元数据摘要。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/plugin_package.dart';
import '../../domain/models/st_extension_diagnosis.dart';
import 'plugin_json_reader.dart';
import 'plugin_manifest_codec.dart';

abstract final class StExtensionManifestReader {
  static StExtensionManifestSummary read(Map<String, Uint8List> files) {
    try {
      final bytes = files['manifest.json'];
      if (bytes == null || bytes.length > 64 * 1024) {
        _fail('manifest', '扩展包缺少有效的根目录清单');
      }
      final text = utf8.decode(bytes);
      PluginJsonReader(text).check();
      final value = jsonDecode(text);
      if (value is! Map<String, dynamic>) {
        _fail('manifest', '扩展清单必须是对象');
      }
      String? string(String key, int max, {bool allowEmpty = false}) {
        if (!value.containsKey(key)) {
          return null;
        }
        final item = value[key];
        if (item is! String ||
            (!allowEmpty && item.trim().isEmpty) ||
            item.length > max ||
            item.runes.any((rune) => rune < 32 || rune == 127)) {
          _fail('manifest', '扩展清单字段无效');
        }
        return item;
      }

      List<String> dependencies(String key) {
        if (!value.containsKey(key)) {
          return const [];
        }
        final items = value[key];
        if (items is! List || items.length > 64) {
          _fail('manifest', '扩展依赖声明无效或超限');
        }
        final result = <String>[];
        for (final item in items) {
          if (item is! String ||
              item.length > 128 ||
              !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_./-]*$').hasMatch(item) ||
              item.split('/').any((part) => part.isEmpty || part == '..')) {
            _fail('manifest', '扩展依赖标识无效');
          }
          result.add(item);
        }
        if (result.toSet().length != result.length) {
          _fail('manifest', '扩展清单包含重复依赖');
        }
        return result;
      }

      bool file(String key, Set<String> suffixes) {
        final path = string(key, 240, allowEmpty: true);
        if (path == null || path.isEmpty) {
          return false;
        }
        PluginManifestCodec.checkPath(path);
        if (!suffixes.any(path.toLowerCase().endsWith)) {
          _fail('entry', '扩展清单引用的文件类型无效');
        }
        if (!files.containsKey(path)) {
          _fail('entry', '扩展清单引用的文件不存在');
        }
        return true;
      }

      final displayName = string('display_name', 120);
      if (displayName == null) {
        _fail('manifest', '扩展清单缺少显示名称');
      }
      final minimum = value['minimum_client_version'] == null
          ? null
          : string('minimum_client_version', 64);
      if (minimum != null &&
          !RegExp(
            r'^\d{1,5}\.\d{1,5}\.\d{1,5}(?:-[A-Za-z0-9.-]{1,32})?$',
          ).hasMatch(minimum)) {
        _fail('manifest', '扩展最低客户端版本无效');
      }
      final hooks = value['hooks'];
      if (value.containsKey('hooks') &&
          (hooks is! Map<String, dynamic> ||
              hooks.length > 16 ||
              hooks.entries.any(
                (entry) =>
                    !_identifier(entry.key) ||
                    entry.value is! String ||
                    !_identifier(entry.value as String),
              ))) {
        _fail('manifest', '扩展钩子声明无效');
      }
      final interceptor = string('generate_interceptor', 128);
      if (interceptor != null && !_identifier(interceptor)) {
        _fail('manifest', '扩展生成拦截声明无效');
      }
      final locales = value['i18n'];
      if (value.containsKey('i18n')) {
        if (locales is! Map<String, dynamic> || locales.length > 64) {
          _fail('manifest', '扩展语言资源声明无效');
        }
        for (final entry in locales.entries) {
          final path = entry.value;
          if (entry.key.length > 32 || path is! String) {
            _fail('manifest', '扩展语言资源声明无效');
          }
          PluginManifestCodec.checkPath(path);
          if (!path.endsWith('.json') || !files.containsKey(path)) {
            _fail('entry', '扩展语言资源不存在或类型无效');
          }
        }
      }
      const known = {
        'display_name',
        'loading_order',
        'requires',
        'optional',
        'dependencies',
        'js',
        'css',
        'hooks',
        'generate_interceptor',
        'minimum_client_version',
        'i18n',
        'author',
        'version',
        'homePage',
        'auto_update',
      };
      return StExtensionManifestSummary(
        displayName: displayName,
        requiredModules: dependencies('requires'),
        optionalModules: dependencies('optional'),
        extensionDependencies: dependencies('dependencies'),
        minimumClientVersion: minimum,
        hasScript: file('js', {'.js', '.mjs', '.cjs'}),
        hasStyle: file('css', {'.css'}),
        hasHooks: hooks is Map && hooks.isNotEmpty,
        hasGenerationInterceptor: interceptor != null,
        unknownFieldCount: value.keys.where((key) => !known.contains(key)).length,
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('manifest', '扩展清单不是有效的严格 JSON');
    }
  }

  static bool _identifier(String value) =>
      value.length <= 128 && RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(value);

  static Never _fail(String code, String message) =>
      throw PluginPackageException(code, message);
}
