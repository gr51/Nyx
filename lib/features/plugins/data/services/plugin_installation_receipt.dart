// 编解码私有安装收据，保存不可变已验证文件索引及内容哈希，避免任意目录枚举。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../domain/models/plugin_package.dart';
import 'plugin_archive_validator.dart';
import 'plugin_manifest_codec.dart';

final class PluginInstallationReceipt {
  PluginInstallationReceipt(
    this.installation,
    Map<String, String> hashes, {
    this.requiresVersionIndex = false,
  }) : hashes = Map.unmodifiable(hashes);
  final PluginInstallation installation;
  final Map<String, String> hashes;

  /// v2 收据以版本索引发布为提交点，旧收据允许单版本无索引安装。
  final bool requiresVersionIndex;
}

abstract final class PluginInstallationReceiptCodec {
  static const int? maxBytes = null;

  static List<int> encode(
    PluginInstallation installation,
    ValidatedPluginPackage package,
  ) => utf8.encode(
    jsonEncode({
      'version': 2,
      'manifest': PluginManifestCodec.encode(installation.manifest),
      'digest': installation.digest,
      'installedAt': installation.installedAt.toIso8601String(),
      'source': installation.source.id,
      'grants': installation.grantedCapabilities
          .map((item) => item.id)
          .toList(),
      'files': package.files.map(
        (path, bytes) => MapEntry(path, sha256.convert(bytes).toString()),
      ),
    }),
  );

  static PluginInstallationReceipt decode(Uint8List bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      const requiredKeys = {
        'manifest',
        'digest',
        'installedAt',
        'grants',
        'files',
      };
      const allowedKeys = {...requiredKeys, 'source', 'version'};
      if (value is! Map<String, dynamic> ||
          !requiredKeys.every(value.containsKey) ||
          value.keys.any((key) => !allowedKeys.contains(key)) ||
          (value.containsKey('version') &&
              (value['version'] is! int ||
                  value['version'] != 2 ||
                  !value.containsKey('source'))) ||
          value['digest'] is! String ||
          value['installedAt'] is! String ||
          (value.containsKey('source') && value['source'] is! String) ||
          value['grants'] is! List ||
          value['files'] is! Map<String, dynamic>) {
        _fail('插件安装记录无效');
      }
      final digest = value['digest'] as String;
      if (!PluginManifestCodec.validDigest(digest)) _fail('插件安装指纹无效');
      final source = PluginSource.tryParse(
        value['source'] as String? ?? PluginSource.externalPackage.id,
      );
      if (source == null) {
        _fail('插件安装来源无效');
      }
      final manifest = PluginManifestCodec.decode(
        utf8.encode(jsonEncode(value['manifest'])),
      );
      // 授权等同清单声明；重复、缺失或替换记录的 grants 均在加载时拒绝。
      final rawGrants = value['grants'] as List;
      if (rawGrants.any((item) => item is! String)) {
        _fail('插件授权记录无效');
      }
      final grants = rawGrants.cast<String>().toList(growable: false);
      final declaredIds = manifest.capabilities.map((item) => item.id).toSet();
      if (grants.toSet().length != grants.length ||
          grants.length != declaredIds.length ||
          !declaredIds.containsAll(grants)) {
        _fail('插件授权记录无效');
      }
      final files = value['files'] as Map<String, dynamic>;
      if (files.isEmpty ||
          files.keys.map((path) => path.toLowerCase()).toSet().length !=
              files.length) {
        _fail('插件文件索引大小无效');
      }
      final declared = {
        'manifest.json',
        manifest.entry,
        ?manifest.applicationImportEntry,
        ...manifest.css,
        ...manifest.assets,
      };
      if (!declared.every(files.containsKey)) _fail('插件文件索引缺少清单引用');
      final hashes = <String, String>{};
      for (final entry in files.entries) {
        PluginManifestCodec.checkPath(entry.key);
        if (entry.value is! String ||
            !PluginManifestCodec.validDigest(entry.value as String)) {
          _fail('插件文件索引哈希无效');
        }
        if (!declared.contains(entry.key) &&
            (entry.key.startsWith('assets/') ||
                (!entry.key.endsWith('.js') && !entry.key.endsWith('.mjs')))) {
          _fail('插件文件索引含非插件文件');
        }
        hashes[entry.key] = entry.value as String;
      }
      return PluginInstallationReceipt(
        PluginInstallation(
          manifest: manifest,
          digest: digest,
          installedAt: DateTime.parse(value['installedAt'] as String),
          grantedCapabilities: manifest.capabilities,
          source: source,
        ),
        hashes,
        requiresVersionIndex: value.containsKey('version'),
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('插件安装记录无效');
    }
  }

  static Never _fail(String message) =>
      throw PluginPackageException('storage', message);
}
