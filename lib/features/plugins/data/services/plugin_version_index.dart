// 编解码已提交安装的当前与上一版摘要。
import 'dart:convert';

import '../../../../core/storage/strict_json.dart';
import 'plugin_manifest_codec.dart';

/// 新安装通过 [filename] 发布 [active]，旧单版本安装在写入时补齐索引。
final class PluginVersionIndex {
  const PluginVersionIndex(this.active, [this.previous]);

  static const filename = '.versions.json';
  static const maxBytes = 256;

  final String active;
  final String? previous;

  Set<String> get retained => {active, ?previous};

  List<int> encode() => utf8.encode(
    jsonEncode({'active': active, if (previous != null) 'previous': previous}),
  );

  static PluginVersionIndex decode(List<int> bytes) {
    if (bytes.length > maxBytes) throw const FormatException('版本索引超限');
    final text = utf8.decode(bytes);
    final value = decodeStrictJsonText(text, maxDepth: 32);
    if (value is! Map ||
        value.keys.any((key) => key != 'active' && key != 'previous')) {
      throw const FormatException('版本索引格式无效');
    }
    final active = value['active'];
    final previous = value['previous'];
    if (active is! String ||
        !PluginManifestCodec.validDigest(active) ||
        (value.containsKey('previous') &&
            (previous is! String ||
                previous == active ||
                !PluginManifestCodec.validDigest(previous)))) {
      throw const FormatException('版本索引摘要无效');
    }
    return PluginVersionIndex(active, previous as String?);
  }
}
