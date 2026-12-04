// 验证审核离线脚本及许可证完整打包，并保持依赖版本和兼容别名准确。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_offline_catalog.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_assets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'reviewed runtime libraries and their licenses are bundled intact',
    () async {
      final manifest = await loadCompatibilityBundledScripts(
        availableBytes: compatibilityMaxTotalScriptAssetBytes,
      );
      expect(
        manifest.entries.map((entry) => entry.name),
        containsAll([
          'vendor/lodash-4.18.1.js',
          'vendor/vue/3.5.13/vue.esm-browser.prod.js',
          'vendor/zod-4.4.3.js',
          'vendor/zod-3.24.4.js',
          'vendor/yaml-2.9.1.js',
          'vendor/js-yaml-5.5.0.js',
        ]),
      );
      final zod4 = manifest.entries.singleWhere(
        (entry) => entry.name == 'vendor/zod-4.4.3.js',
      );
      expect(zod4.aliases, isEmpty);
      final yaml = manifest.entries.singleWhere(
        (entry) => entry.name == 'vendor/yaml-2.9.1.js',
      );
      expect(yaml.version, '2.9.1');
      expect(yaml.licenseId, 'ISC');
      expect(yaml.aliases, isEmpty);
      expect(
        manifest
            .find('https://cdn.jsdelivr.net/npm/zod@3.24.4/lib/index.mjs')
            ?.version,
        '3.24.4',
      );
    },
  );

  test(
    'a damaged license fails closed without dropping other libraries',
    () async {
      final manifest = await loadCompatibilityBundledScripts(
        availableBytes: compatibilityMaxTotalScriptAssetBytes,
        bundle: _DamagedLicenseBundle(),
      );
      expect(
        manifest.entries.any((entry) => entry.name == 'vendor/zod-4.4.3.js'),
        isFalse,
      );
      expect(
        manifest.entries.any(
          (entry) => entry.name == 'vendor/lodash-4.18.1.js',
        ),
        isTrue,
      );
    },
  );

  test('a zero-byte budget never registers a runtime library', () async {
    final manifest = await loadCompatibilityBundledScripts(availableBytes: 0);
    expect(manifest.entries, isEmpty);
  });
}

class _DamagedLicenseBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) {
    if (key.endsWith('/LICENSE.zod-4.4.3.txt')) {
      return Future.value(ByteData(1));
    }
    return rootBundle.load(key);
  }
}
