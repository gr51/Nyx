// 登记自有文档样式和本角色托管的离线素材，从不请求第三方资源。
import 'dart:convert';
import 'dart:typed_data';

import 'compatibility_assets.dart';
import 'compatibility_script_assets.dart';

/// 表内内容均为本应用源码；没有 jQuery、Vue、Tailwind 或其他第三方替代包。
/// 只允许登记的精确路径，资源地址由 CompatibilityAssets.resolve 解析。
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
