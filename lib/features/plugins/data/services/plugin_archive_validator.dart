// 校验插件清单和声明文件，复用共享有界 ZIP reader 的安全边界。
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../domain/models/plugin_manifest.dart';
import '../../domain/models/plugin_package.dart';
import 'plugin_manifest_codec.dart';
import 'plugin_package_limits.dart';
import 'plugin_zip_reader.dart';

export 'plugin_package_limits.dart' show PluginPackageLimits;

final class ValidatedPluginPackage {
  ValidatedPluginPackage._(
    this.manifest,
    this.digest,
    Map<String, Uint8List> files,
  ) : files = Map.unmodifiable(
        files.map((key, value) => MapEntry(key, value.asUnmodifiableView())),
      );
  final PluginManifest manifest;
  final String digest;
  final Map<String, Uint8List> files;
  int get uncompressedBytes =>
      files.values.fold(0, (sum, item) => sum + item.length);
}

final class PluginArchiveValidator {
  const PluginArchiveValidator({this.limits = const PluginPackageLimits()});
  final PluginPackageLimits limits;

  ValidatedPluginPackage validate(List<int> input) {
    try {
      final files = PluginZipReader(limits: limits).read(input);
      final manifestBytes = files['manifest.json'];
      if (manifestBytes == null) {
        _fail('manifest', '插件包缺少根目录 manifest.json');
      }
      final manifest = PluginManifestCodec.decode(manifestBytes);
      final importEntry = manifest.applicationImportEntry;
      if (!files.containsKey(manifest.entry) ||
          (importEntry != null && !files.containsKey(importEntry))) {
        _fail('entry', '插件入口文件不存在');
      }
      final declared = {
        'manifest.json',
        manifest.entry,
        ?importEntry,
        ...manifest.css,
        ...manifest.assets,
      };
      for (final path in [...manifest.css, ...manifest.assets]) {
        if (!files.containsKey(path)) {
          _fail('entry', '插件清单引用的文件不存在');
        }
      }
      for (final path in files.keys) {
        if (declared.contains(path)) {
          continue;
        }
        if (!path.startsWith('assets/') &&
            (path.endsWith('.js') || path.endsWith('.mjs'))) {
          continue;
        }
        _fail('contents', '插件包包含未声明或非插件文件');
      }
      return ValidatedPluginPackage._(
        manifest,
        sha256.convert(input).toString(),
        files,
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('archive', '插件包不是受支持的完整 ZIP');
    }
  }
}

Never _fail(String code, String message) =>
    throw PluginPackageException(code, message);
