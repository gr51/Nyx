// 组装自有文档样式、角色托管图和字体，以及由宿主显式提供的审核脚本清单。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'sandbox_assets.dart';
import 'sandbox_failure.dart';
import 'sandbox_script_assets.dart';

const _sandboxBundle = 'assets/script_sandbox';

// 字节和许可证以 npm 官方固定版本归档为准；需打包的条目标注固定构建器。
// 别名仅登记摘要相同的完整 ESM 路径，不将打包产物冒充 CDN 原始响应。
const _bundledScripts = [
  (
    // 官方 npm 3.7.1 的 UMD 构建经最小包装提供默认导出；选择器、事件与 ajax 行为保持原实现。
    name: 'vendor/jquery-3.7.1.js',
    version: '3.7.1',
    size: 87748,
    sha256: '8659d34a5a8b6dbd88a87fb4e22401851c65f5dc93fbadca1b2d207901e035c5',
    licenseId: 'MIT',
    license: 'LICENSE.jquery-3.7.1.txt',
    licenseSize: 1097,
    licenseSha256:
        'd4db9ebe6f29f5168eac45ad713f055623ac5d0dcd5ba92da23d650ae012020d',
    aliases: <String>[],
  ),
  (
    // 官方 npm lodash 经固定 esbuild 0.25.5 打包；default 导出保留可调用的链式 API。
    name: 'vendor/lodash-4.18.1.js',
    version: '4.18.1',
    size: 73164,
    sha256: '6b241bbceb019f0139a6a8ef201e8485702de6eb56553d71315a27c81cf9ee0e',
    licenseId: 'MIT',
    license: 'LICENSE.lodash-4.18.1.txt',
    licenseSize: 1952,
    licenseSha256:
        'f71e8ed126b46346494aad5486874cd8f0aafe95092ed67d2e3cb6110f939abc',
    aliases: <String>[],
  ),
  (
    name: 'vendor/vue/3.5.13/vue.esm-browser.prod.js',
    version: '3.5.13',
    size: 162653,
    sha256: 'e28585ba6e1f47ab53e4784ccef9d7522437f58391b3dce7ddddce2532d6955e',
    licenseId: 'MIT',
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
    // 与上游 JS-Slash-Runner 固定版本一致；esbuild 0.25.5 将 npm index.js 打成浏览器 ESM。
    name: 'vendor/zod-4.4.3.js',
    version: '4.4.3',
    size: 330739,
    sha256: '253818b07a88cf19fa3eb732379faae025235226c95d604d125e43c8ad0a16d6',
    licenseId: 'MIT',
    license: 'LICENSE.zod-4.4.3.txt',
    licenseSize: 1072,
    licenseSha256:
        '3f1189b28e3866e0d979968d466b78f813f76827cfdca1fbb124cc0a5c8841f8',
    aliases: <String>[],
  ),
  (
    name: 'vendor/zod-3.24.4.js', // npm: lib/index.mjs
    version: '3.24.4',
    size: 157152,
    sha256: '7b13da8c5eaed1e387714af70c0bc4e04f83eb70d0c887e3d3855e051ecc311f',
    licenseId: 'MIT',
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
    // 上游全局 YAML 来自 yaml 2，不是 js-yaml；官方浏览器入口经 esbuild 0.25.5 打包。
    name: 'vendor/yaml-2.9.1.js',
    version: '2.9.1',
    size: 103860,
    sha256: 'f2703002fda7bee0a10aa1b91ec594fb94024be8fa071bba4ef115ba1b77291b',
    licenseId: 'ISC',
    license: 'LICENSE.yaml-2.9.1.txt',
    licenseSize: 738,
    licenseSha256:
        '5bba27375d93e9119f76c1015f7672cf9ad5f70952296e0842fb2243d6376869',
    aliases: <String>[],
  ),
  (
    name: 'vendor/js-yaml-5.5.0.js', // npm: dist/js-yaml.mjs
    version: '5.5.0',
    size: 130603,
    sha256: '213470960d9c2ff1d01f9164e5017749bfc383d8a6ebb8683f35c76e8c6d052b',
    licenseId: 'MIT',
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
bool isCompatibilityBundledModule(SandboxScriptAsset script) =>
    _bundledScripts.any(
      (entry) => entry.name == script.name && entry.sha256 == script.sha256Hex,
    );

/// 将 ESM 本地别名规范为原始登记地址，供浏览器模块导入按完整 URL 匹配。
String? compatibilityBundledModuleUrl(SandboxAssets assets, String url) {
  final script = assets.scriptManifest.find(url);
  return script != null && isCompatibilityBundledModule(script)
      ? script.url
      : null;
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

/// 在静态素材占用后的剩余预算内，校验脚本和随包许可证再登记官方 ESM。
/// 缺失、超预算或校验失败的单项保持未登记，不影响其他本地资源。
Future<SandboxScriptManifest> loadCompatibilityBundledScripts({
  required int availableBytes,
  AssetBundle? bundle,
}) async {
  final source = bundle ?? rootBundle;
  final entries = <SandboxScriptAsset>[];
  var remaining = availableBytes;
  for (final script in _bundledScripts) {
    final itemBytes = script.size + script.licenseSize;
    if (itemBytes > remaining) continue;
    try {
      final data = await source.load('$_sandboxBundle/${script.name}');
      final license = await source.load(
        '$_sandboxBundle/vendor/${script.license}',
      );
      if (data.lengthInBytes != script.size ||
          license.lengthInBytes != script.licenseSize ||
          sha256
                  .convert(
                    data.buffer.asUint8List(
                      data.offsetInBytes,
                      data.lengthInBytes,
                    ),
                  )
                  .toString() !=
              script.sha256 ||
          sha256
                  .convert(
                    license.buffer.asUint8List(
                      license.offsetInBytes,
                      license.lengthInBytes,
                    ),
                  )
                  .toString() !=
              script.licenseSha256) {
        continue;
      }
      entries.add(
        SandboxScriptAsset.reviewed(
          name: script.name,
          mime: compatibilityScriptAssetMime,
          version: script.version,
          licenseId: script.licenseId,
          sha256Hex: script.sha256,
          bytes: Uint8List.sublistView(data),
          aliases: script.aliases,
        ),
      );
      remaining -= itemBytes;
    } on FlutterError {
      // 发行包中没有该条目，仍可登记其他包内脚本。
    } on SandboxException {
      // 不登记校验失败的字节，由依赖盘点报告缺项。
    } on Exception {
      // 资源包载入失败时保持未登记，不影响其他包内脚本。
    }
  }
  return SandboxScriptManifest.reviewed(entries);
}

/// 组装自有样式、角色素材与宿主提供的审核清单。
/// 脚本是否可加载由运行面的会话授权决定。
SandboxAssets compatibilityOfflineAssets({
  Map<String, Uint8List> characterResources = const {},
  SandboxScriptManifest reviewedScripts =
      const SandboxScriptManifest.empty(),
}) => SandboxAssets(
  files: {
    for (final entry in compatibilityOfflineTextResources.entries)
      entry.key: Uint8List.fromList(utf8.encode(entry.value)),
    for (final entry in characterResources.entries)
      'character/${entry.key}': entry.value,
  },
  scriptManifest: reviewedScripts,
);
