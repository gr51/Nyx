// 组装自有文档样式、角色托管图和字体，以及由宿主显式提供的审核脚本清单。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'compatibility_assets.dart';
import 'compatibility_failure.dart';
import 'compatibility_script_assets.dart';

const _compatibilityBundle = 'assets/compatibility';

// 字节和 MIT 许可证以 npm 官方固定版本归档为准；别名仅登记摘要相同的完整 ESM 路径。
const _bundledScripts = [
  (
    name: 'vendor/vue/3.5.13/vue.esm-browser.prod.js',
    version: '3.5.13',
    size: 162653,
    sha256: 'e28585ba6e1f47ab53e4784ccef9d7522437f58391b3dce7ddddce2532d6955e',
    license: 'vue/3.5.13/LICENSE',
    licenseSize: 1091,
    licenseSha256:
        '1bb85cc9b13b81ef41c81c51866172fc345e0503c86726a6755b796590b70175',
    aliases: [
      'https://cdn.jsdelivr.net/npm/vue@3.5.13/dist/vue.esm-browser.prod.js',
      'https://testingcf.jsdelivr.net/npm/vue@3.5.13/dist/vue.esm-browser.prod.js',
      'https://unpkg.com/vue@3.5.13/dist/vue.esm-browser.prod.js',
    ],
  ),
  (
    name: 'vendor/zod-3.24.4.js', // npm: lib/index.mjs
    version: '3.24.4',
    size: 157152,
    sha256: '7b13da8c5eaed1e387714af70c0bc4e04f83eb70d0c887e3d3855e051ecc311f',
    license: 'LICENSE.zod-3.24.4.txt',
    licenseSize: 1072,
    licenseSha256:
        '0225e7c0a96845a7477cd44d75d3dc9c999f673454efa84b54e218415055eece',
    aliases: [
      'https://cdn.jsdelivr.net/npm/zod@3.24.4/lib/index.mjs',
      'https://testingcf.jsdelivr.net/npm/zod@3.24.4/lib/index.mjs',
      'https://unpkg.com/zod@3.24.4/lib/index.mjs',
    ],
  ),
  (
    name: 'vendor/js-yaml-5.5.0.js', // npm: dist/js-yaml.mjs
    version: '5.5.0',
    size: 130603,
    sha256: '213470960d9c2ff1d01f9164e5017749bfc383d8a6ebb8683f35c76e8c6d052b',
    license: 'LICENSE.js-yaml-5.5.0.txt',
    licenseSize: 1084,
    licenseSha256:
        'a07bc24468b9654ce76a547d47a2db282d07733b715db4c73a98bd63961f9550',
    aliases: [
      'https://cdn.jsdelivr.net/npm/js-yaml@5.5.0/dist/js-yaml.mjs',
      'https://testingcf.jsdelivr.net/npm/js-yaml@5.5.0/dist/js-yaml.mjs',
      'https://unpkg.com/js-yaml@5.5.0/dist/js-yaml.mjs',
    ],
  ),
];

/// 判断已登记的字节是否属于应用包内只支持 ESM 的审核版本。
bool isCompatibilityBundledModule(CompatibilityScriptAsset script) =>
    _bundledScripts.any(
      (entry) => entry.name == script.name && entry.sha256 == script.sha256Hex,
    );

/// 将 ESM 本地别名规范为原始登记地址，供浏览器模块导入按完整 URL 匹配。
String? compatibilityBundledModuleUrl(
  CompatibilityAssets assets,
  String url,
) {
  final script = assets.scriptManifest.find(url);
  return script != null && isCompatibilityBundledModule(script) ? script.url : null;
}

/// 应用自有样式按精确路径登记，第三方脚本使用独立的审核清单。
const compatibilityOfflineTextResources = <String, String>{
  'nyx/document-v1.css': '''
/* 约束静态卡片的文档边界和阅读宽度，滚动由会话宿主独占。 */
html,body{box-sizing:border-box!important;width:100%!important;min-width:0!important;max-width:100%!important;overflow:hidden!important;scroll-behavior:auto!important}
body{margin:0;overflow-wrap:anywhere}
*,*::before,*::after{box-sizing:border-box}
img,svg,canvas,video,table{max-width:100%!important}
img{height:auto}
pre{white-space:pre-wrap!important;overflow-wrap:anywhere!important}
''',
};

/// 在静态素材占用后的剩余预算内，校验脚本和随包 MIT 许可证再登记官方 ESM。
/// 缺失、超预算或校验失败的单项保持未登记，不影响其他本地资源。
Future<CompatibilityScriptManifest> loadCompatibilityBundledScripts({
  required int availableBytes,
  AssetBundle? bundle,
}) async {
  final source = bundle ?? rootBundle;
  final entries = <CompatibilityScriptAsset>[];
  var remaining = availableBytes;
  for (final script in _bundledScripts) {
    final itemBytes = script.size + script.licenseSize;
    if (itemBytes > remaining) continue;
    try {
      final data = await source.load('$_compatibilityBundle/${script.name}');
      final license = await source.load(
        '$_compatibilityBundle/vendor/${script.license}',
      );
      if (data.lengthInBytes != script.size ||
          license.lengthInBytes != script.licenseSize ||
          sha256.convert(data.buffer.asUint8List(
                data.offsetInBytes,
                data.lengthInBytes,
              )).toString() !=
              script.sha256 ||
          sha256
                  .convert(license.buffer.asUint8List(
                    license.offsetInBytes,
                    license.lengthInBytes,
                  ))
                  .toString() !=
              script.licenseSha256) {
        continue;
      }
      entries.add(
        CompatibilityScriptAsset.reviewed(
          name: script.name,
          mime: compatibilityScriptAssetMime,
          version: script.version,
          licenseId: 'MIT',
          sha256Hex: script.sha256,
          bytes: Uint8List.sublistView(data),
          aliases: script.aliases,
        ),
      );
      remaining -= itemBytes;
    } on FlutterError {
      // 发行包中没有该条目，仍可登记其他包内脚本。
    } on CompatibilityException {
      // 不登记校验失败的字节，由依赖盘点报告缺项。
    } on Exception {
      // 资源包载入失败时保持未登记，不影响其他包内脚本。
    }
  }
  return CompatibilityScriptManifest.reviewed(entries);
}

/// 组装自有样式、角色素材与宿主提供的审核清单。
/// 脚本是否可加载由运行面的会话授权决定。
CompatibilityAssets compatibilityOfflineAssets({
  Map<String, Uint8List> characterResources = const {},
  CompatibilityScriptManifest reviewedScripts =
      const CompatibilityScriptManifest.empty(),
}) => CompatibilityAssets(
  files: {
    for (final entry in compatibilityOfflineTextResources.entries)
      entry.key: Uint8List.fromList(utf8.encode(entry.value)),
    for (final entry in characterResources.entries)
      'character/${entry.key}': entry.value,
  },
  scriptManifest: reviewedScripts,
);
