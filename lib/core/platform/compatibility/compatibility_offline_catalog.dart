// 登记应用自有的离线文档样式，不冒充第三方 CDN 库或自动联网获取资源。
import 'dart:convert';
import 'dart:typed_data';

import 'compatibility_assets.dart';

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

CompatibilityAssets compatibilityOfflineAssets() => CompatibilityAssets(
  files: {
    for (final entry in compatibilityOfflineTextResources.entries)
      entry.key: Uint8List.fromList(utf8.encode(entry.value)),
  },
);
