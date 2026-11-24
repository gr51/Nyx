// 定义仅描述插件安装包的不可变清单，不包含脚本执行或会话资源映射。
import 'plugin_capability.dart';

final class PluginManifest {
  PluginManifest({
    required this.schemaVersion,
    required this.abiVersion,
    required this.id,
    required this.name,
    required this.version,
    required this.entry,
    Iterable<String> css = const [],
    Iterable<String> assets = const [],
    Iterable<PluginCapability> capabilities = const [],
  }) : css = List.unmodifiable(css),
       assets = List.unmodifiable(assets),
       capabilities = Set.unmodifiable(capabilities);

  final int schemaVersion;
  final int abiVersion;
  final String id;
  final String name;
  final String version;
  final String entry;
  final List<String> css;
  final List<String> assets;
  final Set<PluginCapability> capabilities;
}
